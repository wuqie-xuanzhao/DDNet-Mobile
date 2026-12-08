#ifndef MOBILE_SPECTATOR_LOBBY_PING_H
#define MOBILE_SPECTATOR_LOBBY_PING_H

#include <base/net.h>

#include <engine/shared/masterserver.h>

#include <arpa/inet.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <charconv>
#include <chrono>
#include <cstring>

inline int MobileLobbyPing(const char *pAddress)
{
	NETADDR Address;
	if(net_addr_from_url(&Address, pAddress, nullptr, 0) != 0)
		return -1;
	const bool Ipv6 = (Address.type & NETTYPE_IPV6) != 0;
	const int Socket = socket(Ipv6 ? AF_INET6 : AF_INET, SOCK_DGRAM, 0);
	if(Socket < 0)
		return -1;
	const uint16_t Port = htons(Address.port ? Address.port : 8303);
	sockaddr_in V4{};
	V4.sin_family = AF_INET;
	V4.sin_port = Port;
	std::memcpy(&V4.sin_addr, Address.ip, sizeof(V4.sin_addr));
	sockaddr_in6 V6{};
	V6.sin6_family = AF_INET6;
	V6.sin6_port = Port;
	std::memcpy(&V6.sin6_addr, Address.ip, sizeof(V6.sin6_addr));
#if defined(CONF_PLATFORM_IOS)
	V4.sin_len = sizeof(V4);
	V6.sin6_len = sizeof(V6);
#endif
	const sockaddr *pTarget = Ipv6 ? reinterpret_cast<sockaddr *>(&V6) : reinterpret_cast<sockaddr *>(&V4);
	if(connect(Socket, pTarget, Ipv6 ? sizeof(V6) : sizeof(V4)) != 0)
	{
		close(Socket);
		return -1;
	}

	using namespace std::chrono;
	const auto Start = steady_clock::now();
	const auto Deadline = Start + milliseconds(1200);
	const auto Token = static_cast<unsigned char>(Start.time_since_epoch().count());
	constexpr int HeaderSize = 6 + SERVERBROWSE_SIZE;
	unsigned char aRequest[HeaderSize + 1];
	std::memset(aRequest, 0xff, 6);
	std::memcpy(aRequest + 6, SERVERBROWSE_GETINFO, SERVERBROWSE_SIZE);
	aRequest[HeaderSize] = Token;
	int Ping = -1;
	if(send(Socket, aRequest, sizeof(aRequest), 0) == static_cast<ssize_t>(sizeof(aRequest)))
	{
		pollfd Poll{Socket, POLLIN, 0};
		while(true)
		{
			const auto Remaining = ceil<milliseconds>(Deadline - steady_clock::now()).count();
			if(Remaining <= 0 || poll(&Poll, 1, static_cast<int>(Remaining)) <= 0 || !(Poll.revents & POLLIN))
				break;
			char aResponse[2048];
			const auto Length = recv(Socket, aResponse, sizeof(aResponse), MSG_DONTWAIT);
			if(Length <= HeaderSize || std::memcmp(aResponse + 6, SERVERBROWSE_INFO, SERVERBROWSE_SIZE) != 0)
				continue;
			const char *pBegin = aResponse + HeaderSize;
			const char *pEnd = static_cast<const char *>(std::memchr(pBegin, '\0', Length - HeaderSize));
			int Received = -1;
			if(pEnd)
			{
				const auto Parsed = std::from_chars(pBegin, pEnd, Received);
				if(Parsed.ptr == pEnd && Parsed.ec == std::errc{} && Received == Token)
				{
					Ping = static_cast<int>(duration_cast<milliseconds>(steady_clock::now() - Start).count());
					break;
				}
			}
		}
	}
	close(Socket);
	return Ping;
}

#endif

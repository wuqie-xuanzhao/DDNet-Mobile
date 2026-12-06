#ifndef HARMONYOS_SESSION_H
#define HARMONYOS_SESSION_H

#include <string>

struct CHarmonySession
{
	std::string m_Server;
	std::string m_FollowName;
	std::string m_Demo;
};

const CHarmonySession &HarmonySession();
void RequestHarmonySessionEnd();
bool HarmonySessionEndRequested();

#endif

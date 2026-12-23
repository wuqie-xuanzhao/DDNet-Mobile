#include "lobby_format.h"

#include <cstdint>
#include <string>
#include <unordered_map>

namespace
{
	std::string LowerAscii(std::string Value)
	{
		for(char &Ch : Value)
		{
			if(Ch >= 'A' && Ch <= 'Z')
				Ch = static_cast<char>(Ch - 'A' + 'a');
		}
		return Value;
	}

	bool IsSpace(char Ch)
	{
		return Ch == ' ' || Ch == '\t' || Ch == '\r' || Ch == '\n';
	}

	void SkipSpaces(const std::string &Value, size_t *pIndex)
	{
		while(*pIndex < Value.size() && IsSpace(Value[*pIndex]))
			++*pIndex;
	}

	bool ContainsNoCase(const std::string &LowerHaystack, const char *pNeedle)
	{
		const std::string Needle = LowerAscii(pNeedle);
		return LowerHaystack.find(Needle) != std::string::npos;
	}

	bool IsCjkStart(const std::string &Value, size_t Index)
	{
		if(Index >= Value.size())
			return false;
		const auto First = static_cast<unsigned char>(Value[Index]);
		uint32_t CodePoint = 0;
		if((First & 0xE0) == 0xC0 && Index + 1 < Value.size())
		{
			CodePoint = ((First & 0x1Fu) << 6) | (static_cast<unsigned char>(Value[Index + 1]) & 0x3Fu);
		}
		else if((First & 0xF0) == 0xE0 && Index + 2 < Value.size())
		{
			CodePoint = ((First & 0x0Fu) << 12) | ((static_cast<unsigned char>(Value[Index + 1]) & 0x3Fu) << 6) |
				    (static_cast<unsigned char>(Value[Index + 2]) & 0x3Fu);
		}
		else if((First & 0xF8) == 0xF0 && Index + 3 < Value.size())
		{
			CodePoint = ((First & 0x07u) << 18) | ((static_cast<unsigned char>(Value[Index + 1]) & 0x3Fu) << 12) |
				    ((static_cast<unsigned char>(Value[Index + 2]) & 0x3Fu) << 6) |
				    (static_cast<unsigned char>(Value[Index + 3]) & 0x3Fu);
		}
		return CodePoint >= 0x4E00 && CodePoint <= 0x9FFF;
	}

	bool IsDashAt(const std::string &Value, size_t Index, size_t *pLength)
	{
		if(Index >= Value.size())
			return false;
		if(Value[Index] == '-')
		{
			*pLength = 1;
			return true;
		}
		if(Index + 2 < Value.size() && static_cast<unsigned char>(Value[Index]) == 0xE2 &&
			static_cast<unsigned char>(Value[Index + 1]) == 0x80 &&
			(static_cast<unsigned char>(Value[Index + 2]) == 0x93 || static_cast<unsigned char>(Value[Index + 2]) == 0x94))
		{
			*pLength = 3;
			return true;
		}
		return false;
	}

	std::string ShortenChinaServerName(const std::string &Name)
	{
		const std::string Lower = LowerAscii(Name);
		if(Lower.rfind("ddnet", 0) != 0)
			return Name;
		size_t Index = 5;
		if(Index >= Name.size() || !IsSpace(Name[Index]))
			return Name;
		SkipSpaces(Name, &Index);
		if(Lower.compare(Index, 3, "chn") != 0)
			return Name;
		Index += 3;
		SkipSpaces(Name, &Index);
		const size_t NumberStart = Index;
		while(Index < Name.size() && Name[Index] >= '0' && Name[Index] <= '9')
			++Index;
		if(Index == NumberStart || Index >= Name.size() || !IsSpace(Name[Index]))
			return Name;
		const std::string Number = Name.substr(NumberStart, Index - NumberStart);
		SkipSpaces(Name, &Index);
		const size_t SegmentStart = Index;
		for(size_t Pos = SegmentStart; Pos < Name.size(); Pos++)
		{
			if(!IsSpace(Name[Pos]))
				continue;
			size_t Dash = Pos;
			while(Dash < Name.size() && IsSpace(Name[Dash]))
				++Dash;
			size_t DashLength = 0;
			if(Dash >= Name.size() || !IsDashAt(Name, Dash, &DashLength))
				continue;
			size_t Rest = Dash + DashLength;
			if(Rest >= Name.size() || !IsSpace(Name[Rest]))
				continue;
			SkipSpaces(Name, &Rest);
			if(Rest >= Name.size())
				continue;
			const std::string Segment = Name.substr(SegmentStart, Pos - SegmentStart);
			if(Segment.empty())
				return Name;
			std::string Short = "CHN ";
			Short += Number;
			Short += " ";
			Short += Segment;
			return Short;
		}
		return Name;
	}

	std::string AxiomDifficulty(const std::string &Name, const std::string &Lower)
	{
		if(ContainsNoCase(Lower, "ddmax"))
		{
			if(ContainsNoCase(Lower, "easy"))
				return "DDmaX Easy";
			if(ContainsNoCase(Lower, "next"))
				return "DDmaX Next";
			if(ContainsNoCase(Lower, "pro"))
				return "DDmaX Pro";
			if(ContainsNoCase(Lower, "nut"))
				return "DDmaX Nut";
			return "DDmaX";
		}
		if(ContainsNoCase(Lower, "oldschool") || Name.find("传统") != std::string::npos)
			return "Oldschool";
		if(ContainsNoCase(Lower, "novice") || Name.find("普通") != std::string::npos || Name.find("简单") != std::string::npos)
			return "Novice";
		if(ContainsNoCase(Lower, "moderate") || Name.find("中阶") != std::string::npos)
			return "Moderate";
		if(ContainsNoCase(Lower, "brutal") || Name.find("高阶") != std::string::npos || Name.find("困难") != std::string::npos)
			return "Brutal";
		if(ContainsNoCase(Lower, "insane") || Name.find("疯狂") != std::string::npos)
			return "Insane";
		if(ContainsNoCase(Lower, "dummy") || Name.find("分身") != std::string::npos)
			return "Dummy";
		if(ContainsNoCase(Lower, "solo") || Name.find("单人") != std::string::npos)
			return "Solo";
		if(ContainsNoCase(Lower, "event") || Name.find("活动") != std::string::npos)
			return "活动";
		if(Name.find("极限") != std::string::npos)
			return "极限";
		if(Name.find("训练") != std::string::npos)
			return "训练";
		if(Name.find("娱乐") != std::string::npos)
			return "娱乐";
		return "";
	}

	std::string AxiomShortType(const std::string &Difficulty)
	{
		if(Difficulty == "Novice")
			return "简单";
		if(Difficulty == "Moderate")
			return "普通";
		if(Difficulty == "Brutal")
			return "困难";
		if(Difficulty == "Insane")
			return "疯狂";
		if(Difficulty == "Solo")
			return "单人";
		if(Difficulty == "Dummy")
			return "分身";
		return Difficulty;
	}

	std::string AxiomAxraceShortType(const std::string &Difficulty)
	{
		if(Difficulty == "DDmaX Easy")
			return "古典 Easy";
		if(Difficulty == "DDmaX Next")
			return "古典 Next";
		if(Difficulty == "DDmaX Pro")
			return "古典 Pro";
		if(Difficulty == "DDmaX Nut")
			return "古典 Nut";
		if(Difficulty == "DDmaX")
			return "古典";
		if(Difficulty == "Oldschool")
			return "传统";
		return AxiomShortType(Difficulty);
	}

	std::string AxiomLocation(const std::string &Name)
	{
		static const std::string Star = "\xE2\x9C\xA6";
		const size_t StarPos = Name.find(Star);
		if(StarPos != std::string::npos)
		{
			size_t End = StarPos;
			while(End > 0 && Name[End - 1] == ' ')
				--End;
			size_t Start = End;
			while(Start > 0 && Name[Start - 1] != ' ')
				--Start;
			if(Start < End && IsCjkStart(Name, Start))
				return Name.substr(Start, End - Start);
			return "";
		}
		const std::string Lower = LowerAscii(Name);
		const size_t Brand = Lower.find("axiom");
		if(Brand == std::string::npos)
			return "";
		size_t Start = Brand + 5;
		SkipSpaces(Name, &Start);
		if(!IsCjkStart(Name, Start))
			return "";
		size_t End = Start;
		while(End < Name.size() && !IsSpace(Name[End]))
			++End;
		return Start < End ? Name.substr(Start, End - Start) : "";
	}

	std::string ShortenAxiomServerName(const std::string &Name, const std::string &GameType)
	{
		const std::string Lower = LowerAscii(Name);
		std::string Difficulty = AxiomDifficulty(Name, Lower);
		if(Difficulty.empty())
			return Name;
		if(Name.find("普通") != std::string::npos && !ContainsNoCase(Lower, "novice") && Name.find("简单") == std::string::npos)
			Difficulty = "Moderate";
		const size_t Dash = Name.find(" - ");
		if(Dash == std::string::npos)
			return Name;
		size_t Tail = Dash + 3;
		SkipSpaces(Name, &Tail);
		if(Tail >= Name.size())
			return Name;
		size_t TailEnd = Tail;
		while(TailEnd < Name.size() && !IsSpace(Name[TailEnd]))
			++TailEnd;
		const std::string TailFirst = Name.substr(Tail, TailEnd - Tail);
		const std::string Location = AxiomLocation(Name);
		const std::string ShortDifficulty = ContainsNoCase(LowerAscii(GameType), "axrace") ? AxiomAxraceShortType(Difficulty) : AxiomShortType(Difficulty);
		if(Location.empty())
			return ShortDifficulty + " - " + TailFirst;
		return ShortDifficulty + " - " + TailFirst + " " + Location;
	}

	const std::unordered_map<std::string, std::string> &RegionLabels()
	{
		static const std::unordered_map<std::string, std::string> s_Labels = {
			{"cn", "中国"},
			{"hk", "香港"},
			{"tw", "台湾"},
			{"mo", "澳门"},
			{"jp", "日本"},
			{"kr", "韩国"},
			{"sg", "新加坡"},
			{"th", "泰国"},
			{"vn", "越南"},
			{"id", "印度尼西亚"},
			{"in", "印度"},
			{"my", "马来西亚"},
			{"ph", "菲律宾"},
			{"de", "德国"},
			{"fr", "法国"},
			{"nl", "荷兰"},
			{"fi", "芬兰"},
			{"pl", "波兰"},
			{"ru", "俄罗斯"},
			{"tr", "土耳其"},
			{"gb", "英国"},
			{"uk", "英国"},
			{"us", "美国"},
			{"ca", "加拿大"},
			{"br", "巴西"},
			{"cl", "智利"},
			{"ar", "阿根廷"},
			{"au", "澳大利亚"},
			{"za", "南非"},
			{"ua", "乌克兰"},
			{"se", "瑞典"},
			{"es", "西班牙"},
			{"it", "意大利"},
			{"cz", "捷克"},
			{"at", "奥地利"},
			{"ch", "瑞士"},
			{"be", "比利时"},
			{"dk", "丹麦"},
			{"no", "挪威"},
			{"eu", "欧洲"},
			{"as", "亚洲"},
			{"na", "北美洲"},
			{"sa", "南美洲"},
			{"af", "非洲"},
			{"oc", "大洋洲"},
		};
		return s_Labels;
	}
} // namespace

std::string qm_spectator_api::ServerDisplayName(const char *pName, const char *pGameType)
{
	if(pName == nullptr)
		return "";
	const std::string Name(pName);
	const std::string GameType = pGameType != nullptr ? pGameType : "";
	if(LowerAscii(Name).find("axiom") == std::string::npos)
		return ShortenChinaServerName(Name);
	return ShortenAxiomServerName(Name, GameType);
}

std::string qm_spectator_api::ServerRegionCode(const char *pLocation)
{
	if(pLocation == nullptr)
		return "";
	std::string Value(pLocation);
	while(!Value.empty() && IsSpace(Value.front()))
		Value.erase(Value.begin());
	while(!Value.empty() && IsSpace(Value.back()))
		Value.pop_back();
	if(Value.empty())
		return "";
	const size_t Colon = Value.rfind(':');
	if(Colon != std::string::npos)
		Value = Value.substr(Colon + 1);
	while(!Value.empty() && IsSpace(Value.front()))
		Value.erase(Value.begin());
	while(!Value.empty() && IsSpace(Value.back()))
		Value.pop_back();
	return LowerAscii(Value);
}

std::string qm_spectator_api::ServerRegionLabel(const std::string &Code)
{
	if(Code.empty())
		return "";
	const auto &Labels = RegionLabels();
	const auto It = Labels.find(Code);
	if(It != Labels.end())
		return It->second;
	std::string Upper = Code;
	for(char &Ch : Upper)
	{
		if(Ch >= 'a' && Ch <= 'z')
			Ch = static_cast<char>(Ch - 'a' + 'A');
	}
	return Upper;
}

bool qm_spectator_api::ServerRegionKnown(const std::string &Code)
{
	const auto &Labels = RegionLabels();
	return Labels.find(Code) != Labels.end();
}

std::string qm_spectator_api::NormalizeBookmarkAddress(const char *pInput)
{
	if(pInput == nullptr)
		return "";
	std::string Raw(pInput);
	while(!Raw.empty() && IsSpace(Raw.front()))
		Raw.erase(Raw.begin());
	while(!Raw.empty() && IsSpace(Raw.back()))
		Raw.pop_back();
	if(Raw.empty())
		return "";
	std::string Scheme = "tw-0.6+udp";
	std::string Authority = Raw;
	const size_t SchemeEnd = Raw.find("://");
	if(SchemeEnd != std::string::npos)
	{
		Scheme = Raw.substr(0, SchemeEnd);
		Authority = Raw.substr(SchemeEnd + 3);
	}
	if(Scheme != "tw-0.6+udp" && Scheme != "tw-0.7+udp")
		return "";
	if(Authority.empty())
		return "";
	for(const char Ch : Authority)
	{
		if(Ch == '/' || Ch == '?' || Ch == '#' || Ch == '@' || IsSpace(Ch) || static_cast<unsigned char>(Ch) < 0x20)
			return "";
	}
	const size_t Colon = Authority.rfind(':');
	if(Colon == std::string::npos || Colon == 0 || Colon + 1 >= Authority.size())
		return "";
	const std::string HostRaw = Authority.substr(0, Colon);
	const std::string PortText = Authority.substr(Colon + 1);
	if(PortText.size() > 5)
		return "";
	uint32_t Port = 0;
	for(const char Ch : PortText)
	{
		if(Ch < '0' || Ch > '9')
			return "";
		Port = Port * 10 + static_cast<uint32_t>(Ch - '0');
	}
	if(Port < 1 || Port > 65535)
		return "";
	const std::string Host = LowerAscii(HostRaw);
	if(Host.size() >= 2 && Host.front() == '[' && Host.back() == ']')
	{
		const std::string Inner = Host.substr(1, Host.size() - 2);
		if(Inner.empty())
			return "";
		for(const char Ch : Inner)
		{
			if(!((Ch >= '0' && Ch <= '9') || (Ch >= 'a' && Ch <= 'f') || Ch == '.' || Ch == ':'))
				return "";
		}
	}
	else
	{
		for(const char Ch : Host)
		{
			if(!((Ch >= 'a' && Ch <= 'z') || (Ch >= '0' && Ch <= '9') || Ch == '.' || Ch == '_' || Ch == '-'))
				return "";
		}
	}
	std::string Result = Scheme;
	Result += "://";
	Result += Host;
	Result += ":";
	Result += std::to_string(Port);
	return Result;
}

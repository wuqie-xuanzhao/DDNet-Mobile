#import <Foundation/Foundation.h>

#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

#include <execinfo.h>

static int g_CrashWritten = 0;
static int g_CrashFinished = 0;
static alignas(16) char g_aAltStack[64 * 1024] = "";
static char g_aSignalLogPath[1024] = "";
static char g_aPendingMarkerPath[1024] = "";
static char g_aInfoHeader[2048] = "";
static size_t g_InfoHeaderLength = 0;

static void WriteAll(int Fd, const char *pData, size_t Length)
{
	while(Length > 0)
	{
		const ssize_t Written = write(Fd, pData, Length);
		if(Written <= 0)
			return;
		pData += Written;
		Length -= static_cast<size_t>(Written);
	}
}

static void WriteString(int Fd, const char *pData)
{
	size_t Length = 0;
	while(pData[Length] != '\0')
		Length++;
	WriteAll(Fd, pData, Length);
}

static void WriteNumber(int Fd, long Value)
{
	char aBuffer[32];
	size_t Pos = sizeof(aBuffer);
	unsigned long Magnitude;
	if(Value < 0)
		Magnitude = static_cast<unsigned long>(-(Value + 1)) + 1UL;
	else
		Magnitude = static_cast<unsigned long>(Value);
	do
	{
		aBuffer[--Pos] = static_cast<char>('0' + (Magnitude % 10UL));
		Magnitude /= 10UL;
	} while(Magnitude != 0UL);
	if(Value < 0)
		aBuffer[--Pos] = '-';
	WriteAll(Fd, aBuffer + Pos, sizeof(aBuffer) - Pos);
}

static void WriteHex(int Fd, uintptr_t Value)
{
	static const char s_aHex[] = "0123456789abcdef";
	char aBuffer[2 + sizeof(uintptr_t) * 2];
	size_t Pos = sizeof(aBuffer);
	do
	{
		aBuffer[--Pos] = s_aHex[Value & 0xF];
		Value >>= 4;
	} while(Value != 0);
	aBuffer[--Pos] = 'x';
	aBuffer[--Pos] = '0';
	WriteAll(Fd, aBuffer + Pos, sizeof(aBuffer) - Pos);
}

static void MarkPendingCrash(void)
{
	if(g_aPendingMarkerPath[0] == '\0')
		return;
	const int Fd = open(g_aPendingMarkerPath, O_WRONLY | O_CREAT | O_TRUNC, 0600);
	if(Fd >= 0)
	{
		WriteAll(Fd, "1", 1);
		close(Fd);
	}
}

static NSString *CrashLogDirectory()
{
	NSArray<NSString *> *pPaths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
	NSString *pDocuments = pPaths.firstObject;
	if(pDocuments == nil)
		pDocuments = NSTemporaryDirectory();
	NSString *pDirectory = [pDocuments stringByAppendingPathComponent:@"CrashLogs"];
	[[NSFileManager defaultManager] createDirectoryAtPath:pDirectory withIntermediateDirectories:YES attributes:nil error:nil];
	return pDirectory;
}

static void PruneCrashLogs(NSString *pDirectory)
{
	NSFileManager *pManager = [NSFileManager defaultManager];
	NSArray<NSString *> *pNames = [pManager contentsOfDirectoryAtPath:pDirectory error:nil];
	NSMutableArray<NSDictionary *> *pFiles = [NSMutableArray array];
	for(NSString *pName in pNames)
	{
		if(![pName hasPrefix:@"DDNet-crash-"] || ![pName hasSuffix:@".txt"])
			continue;
		NSString *pPath = [pDirectory stringByAppendingPathComponent:pName];
		NSDictionary *pAttributes = [pManager attributesOfItemAtPath:pPath error:nil];
		NSDate *pDate = pAttributes[NSFileModificationDate] ?: [NSDate distantPast];
		[pFiles addObject:@{@"path": pPath, @"date": pDate}];
	}
	[pFiles sortUsingComparator:^NSComparisonResult(NSDictionary *pFirst, NSDictionary *pSecond) {
		return [pSecond[@"date"] compare:pFirst[@"date"]];
	}];
	for(NSUInteger i = 30; i < pFiles.count; i++)
	{
		[pManager removeItemAtPath:pFiles[i][@"path"] error:nil];
	}
}

static void DDNetHandleException(NSException *pException)
{
	@try
	{
		NSString *pDirectory = CrashLogDirectory();
		const time_t Now = time(nullptr);
		NSString *pFileName = [NSString stringWithFormat:@"DDNet-crash-exception-%ld-%d.txt", static_cast<long>(Now), getpid()];
		NSString *pPath = [pDirectory stringByAppendingPathComponent:pFileName];
		NSMutableString *pBody = [NSMutableString string];
		[pBody appendFormat:@"time=%@\n", [NSDate date]];
		[pBody appendString:[NSString stringWithUTF8String:g_aInfoHeader]];
		[pBody appendString:@"kind=exception\n"];
		[pBody appendFormat:@"exception_name=%@\n", pException.name ?: @""];
		[pBody appendFormat:@"exception_reason=%@\n", pException.reason ?: @""];
		[pBody appendString:@"--- callStackSymbols ---\n"];
		for(NSString *pLine in pException.callStackSymbols)
		{
			[pBody appendFormat:@"%@\n", pLine];
		}
		[pBody appendString:@"--- callStackReturnAddresses ---\n"];
		for(NSNumber *pAddress in pException.callStackReturnAddresses)
		{
			[pBody appendFormat:@"%@\n", pAddress];
		}
		[pBody appendString:@"--- userInfo ---\n"];
		[pBody appendFormat:@"%@\n", pException.userInfo.description ?: @"(none)"];
		if([pBody writeToFile:pPath atomically:YES encoding:NSUTF8StringEncoding error:nil])
		{
			__atomic_store_n(&g_CrashWritten, 1, __ATOMIC_RELEASE);
			MarkPendingCrash();
			__atomic_store_n(&g_CrashFinished, 1, __ATOMIC_RELEASE);
			PruneCrashLogs(pDirectory);
		}
	}
	@catch(NSException *pIgnored)
	{
	}
}

static void DDNetResetSignalAndReraise(int Signal)
{
	struct sigaction Action;
	memset(&Action, 0, sizeof(Action));
	Action.sa_handler = SIG_DFL;
	sigemptyset(&Action.sa_mask);
	sigaction(Signal, &Action, nullptr);
	raise(Signal);
}

static void DDNetCrashSignalHandler(int Signal, siginfo_t *pInfo, void *pContext)
{
	(void)pContext;
	if(__atomic_exchange_n(&g_CrashWritten, 1, __ATOMIC_ACQ_REL) != 0)
	{
		// Let the winning handler finish writing the shared log before terminating.
		for(int Wait = 0; Wait < 2000 && !__atomic_load_n(&g_CrashFinished, __ATOMIC_ACQUIRE); Wait++)
			sched_yield();
		DDNetResetSignalAndReraise(Signal);
		return;
	}
	bool Wrote = false;
	const int Fd = open(g_aSignalLogPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if(Fd >= 0)
	{
		WriteAll(Fd, g_aInfoHeader, g_InfoHeaderLength);
		WriteString(Fd, "kind=signal\nsignal=");
		WriteNumber(Fd, Signal);
		WriteString(Fd, "\npid=");
		WriteNumber(Fd, getpid());
		if(pInfo != nullptr)
		{
			WriteString(Fd, "\nsi_code=");
			WriteNumber(Fd, pInfo->si_code);
			WriteString(Fd, "\nfault_addr=");
			WriteHex(Fd, reinterpret_cast<uintptr_t>(pInfo->si_addr));
		}
		void *apFrames[64];
		const int Count = backtrace(apFrames, 64);
		WriteString(Fd, "\n--- backtrace ---\n");
		for(int i = 0; i < Count; i++)
		{
			WriteString(Fd, "#");
			WriteNumber(Fd, i);
			WriteString(Fd, " ");
			WriteHex(Fd, reinterpret_cast<uintptr_t>(apFrames[i]));
			WriteString(Fd, "\n");
		}
		close(Fd);
		Wrote = true;
	}
	if(Wrote)
		MarkPendingCrash();
	__atomic_store_n(&g_CrashFinished, 1, __ATOMIC_RELEASE);
	DDNetResetSignalAndReraise(Signal);
}

extern "C" void DDNetInstallCrashHandlers(void)
{
	static bool s_Installed = false;
	if(s_Installed)
		return;
	s_Installed = true;

	NSDictionary *pInfo = [[NSBundle mainBundle] infoDictionary];
	NSString *pVersion = pInfo[@"CFBundleShortVersionString"] ?: @"?";
	NSString *pBuild = pInfo[@"CFBundleVersion"] ?: @"?";
	const NSOperatingSystemVersion OsVersion = NSProcessInfo.processInfo.operatingSystemVersion;
	struct utsname UtsName;
	memset(&UtsName, 0, sizeof(UtsName));
	uname(&UtsName);
	NSString *pHeader = [NSString stringWithFormat:@"platform=iOS\napp=%@ (%@)\nios=iOS %ld.%ld.%ld\ndevice=%s\n",
		pVersion, pBuild, static_cast<long>(OsVersion.majorVersion), static_cast<long>(OsVersion.minorVersion),
		static_cast<long>(OsVersion.patchVersion), UtsName.machine];
	[pHeader getCString:g_aInfoHeader maxLength:sizeof(g_aInfoHeader) encoding:NSUTF8StringEncoding];
	g_InfoHeaderLength = strlen(g_aInfoHeader);

	NSString *pDirectory = CrashLogDirectory();
	PruneCrashLogs(pDirectory);
	NSString *pPendingPath = [pDirectory stringByAppendingPathComponent:@".pending"];
	snprintf(g_aPendingMarkerPath, sizeof(g_aPendingMarkerPath), "%s", pPendingPath.fileSystemRepresentation);
	NSString *pSignalPath = [pDirectory stringByAppendingPathComponent:
		[NSString stringWithFormat:@"DDNet-crash-signal-%d.txt", getpid()]];
	snprintf(g_aSignalLogPath, sizeof(g_aSignalLogPath), "%s", pSignalPath.fileSystemRepresentation);

	// Warm up libunwind before a signal handler needs it.
	void *apWarmup[4];
	(void)backtrace(apWarmup, 4);

	NSSetUncaughtExceptionHandler(&DDNetHandleException);
	stack_t AltStack;
	memset(&AltStack, 0, sizeof(AltStack));
	AltStack.ss_sp = g_aAltStack;
	AltStack.ss_size = sizeof(g_aAltStack);
	const bool HasAltStack = sigaltstack(&AltStack, nullptr) == 0;
	struct sigaction Action;
	memset(&Action, 0, sizeof(Action));
	Action.sa_sigaction = DDNetCrashSignalHandler;
	Action.sa_flags = SA_SIGINFO | (HasAltStack ? SA_ONSTACK : 0);
	sigemptyset(&Action.sa_mask);
	const int aSignals[] = {SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE, SIGTRAP};
	for(const int Signal : aSignals)
	{
		sigaction(Signal, &Action, nullptr);
	}
}

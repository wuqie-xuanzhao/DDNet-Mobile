// 测试专用桩：仅 bundled Linux libcurl 缺少 curl_easy_perform 时编入 testrunner
// （该库只有 multi 接口符号，供引擎 http_curl.cpp 用）。server_browser_service.cpp
// 进测试构建只是为了让 spectator_api.cpp 的其余函数有地方链，FetchJson 不会被真调用
// （测试不触发 Refresh）。这个桩让链接通过；真实移动端构建用完整 libcurl，不受影响。
#include <curl/curl.h>

extern "C" CURLcode curl_easy_perform(CURL * /*pCurl*/)
{
	return CURLE_UNSUPPORTED_PROTOCOL;
}

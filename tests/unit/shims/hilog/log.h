// Host-test shim: hilog macros become no-ops.
#ifndef WPR_TEST_HILOG_SHIM_H
#define WPR_TEST_HILOG_SHIM_H
#define LOG_APP 0
#define OH_LOG_INFO(...) ((void)0)
#define OH_LOG_ERROR(...) ((void)0)
#define OH_LOG_WARN(...) ((void)0)
#endif

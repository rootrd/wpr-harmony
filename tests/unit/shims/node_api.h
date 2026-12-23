// Minimal host-test shim for node_api.h: lets tests compile wpr_core.cpp with g++
// and call ValidateXapFile directly, without any NAPI runtime.
#ifndef WPR_TEST_NODE_API_SHIM_H
#define WPR_TEST_NODE_API_SHIM_H
#include <stddef.h>

typedef void *napi_env;
typedef void *napi_value;
typedef void *napi_callback_info;
typedef int napi_status;
typedef napi_value (*napi_callback)(napi_env, napi_callback_info);
typedef enum {
  napi_undefined, napi_null, napi_boolean, napi_number, napi_string,
  napi_symbol, napi_object, napi_function, napi_external, napi_bigint
} napi_valuetype;

#define napi_ok 0
#define NAPI_AUTO_LENGTH ((size_t)-1)

static inline napi_status napi_create_function(napi_env, const char *, size_t, napi_callback, void *, napi_value *result) {
  *result = nullptr;
  return napi_ok;
}
static inline napi_status napi_set_named_property(napi_env, napi_value, const char *, napi_value) { return napi_ok; }
static inline napi_status napi_create_string_utf8(napi_env, const char *, size_t, napi_value *result) {
  *result = nullptr;
  return napi_ok;
}
static inline napi_status napi_get_cb_info(napi_env, napi_callback_info, size_t *, napi_value *, napi_value *, void **) {
  return 1; // failure: argc lookup yields "no args" for callers
}
static inline napi_status napi_typeof(napi_env, napi_value, napi_valuetype *) { return 1; }
static inline napi_status napi_get_value_string_utf8(napi_env, napi_value, char *, size_t, size_t *len) {
  if (len) *len = 0;
  return 1;
}
#define NAPI_MODULE(name, fn)
#endif

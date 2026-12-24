// What Swift needs from QuickJS-ng. Swift can't import its macros.
#ifndef CQUICKJS_H
#define CQUICKJS_H

#include "quickjs.h"

static inline JSValue qt_undefined(void) { return JS_UNDEFINED; }
static inline JSValue qt_null(void) { return JS_NULL; }
static inline JSValue qt_exception(void) { return JS_EXCEPTION; }
static inline JSValue qt_bool(bool value) { return value ? JS_TRUE : JS_FALSE; }
static inline const int qt_eval_module(void) { return JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY; }
static inline const int qt_eval_global(void) { return JS_EVAL_TYPE_GLOBAL; }
static inline JSModuleDef *qt_module(JSValue value) { return (JSModuleDef *)JS_VALUE_GET_PTR(value); }

#endif

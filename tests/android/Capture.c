#include <jni.h>

// Only the engine's JNI sink is replaced. Reflection, dispatch, conversion and NativeCall are real.
static void capture(JNIEnv *env, const char *name, const char *signature, jvalue *args) {
    jclass cls = (*env)->FindClass(env, "io/jasper/wortise/BridgeTests");
    jmethodID method = (*env)->GetStaticMethodID(env, cls, name, signature);
    (*env)->CallStaticVoidMethodA(env, cls, method, args);
}
#define BRIDGE(name) Java_com_jaspergameengine_bridge_JasperNative_##name

JNIEXPORT void JNICALL BRIDGE(nativeComplete)(JNIEnv *env, jclass cls, jlong id, jstring json, jstring code, jstring message) {
    jvalue args[] = {{.j = id}, {.l = json}, {.l = code}};
    capture(env, "complete", "(JLjava/lang/String;Ljava/lang/String;)V", args);
}
JNIEXPORT void JNICALL BRIDGE(nativeEmit)(JNIEnv *env, jclass cls, jstring plugin, jstring event, jstring json) {
    jvalue args[] = {{.l = plugin}, {.l = event}, {.l = json}};
    capture(env, "event", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V", args);
}
JNIEXPORT void JNICALL BRIDGE(nativePauseEngine)(JNIEnv *env, jclass cls) {
    jvalue args[] = {{.i = 1}};
    capture(env, "pause", "(I)V", args);
}
JNIEXPORT void JNICALL BRIDGE(nativeResumeEngine)(JNIEnv *env, jclass cls) {
    jvalue args[] = {{.i = -1}};
    capture(env, "pause", "(I)V", args);
}

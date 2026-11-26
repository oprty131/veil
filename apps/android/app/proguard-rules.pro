# Tink (AndroidX Security) references annotations that are not shipped at runtime.
-dontwarn com.google.errorprone.annotations.**

# WebRTC is a prefixed JNI library. R8 must not rename or remove its
# Java classes: the native library binds them by name at runtime.
-keep class livekit.org.webrtc.** { *; }
-keep class org.webrtc.** { *; }
-keepclassmembers class livekit.org.webrtc.** { native <methods>; }
-keepclassmembers class org.webrtc.** { native <methods>; }
-dontwarn livekit.org.webrtc.**

# Native core + JNI callback surface
-keep class app.veil.mobile.core.** { *; }
-keepclasseswithmembernames class * {
    native <methods>;
}
-keep class app.veil.mobile.core.VeilCore$Companion { *; }

# kotlinx.serialization generated serializers
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.**
-keepclassmembers class **$$serializer {
    *** descriptor;
}
-keepclasseswithmembers class ** {
    kotlinx.serialization.KSerializer serializer(...);
}

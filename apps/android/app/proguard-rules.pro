# Tink (AndroidX Security) references annotations that are not shipped at runtime.
-dontwarn com.google.errorprone.annotations.**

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

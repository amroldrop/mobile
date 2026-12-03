# AmrolDrop native plugin & Flutter engine R8 keep rules
# (MLKit, CameraX, and Tink already bundle their own consumer-proguard-rules.pro)
-keep class com.droplink.droplink.** { *; }
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**
-dontwarn org.bouncycastle.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**

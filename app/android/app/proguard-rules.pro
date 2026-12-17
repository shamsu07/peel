# Streaming formats are excluded from the build (see build.gradle.kts);
# plugins still mention them, so don't fail on the missing classes.
-dontwarn androidx.media3.exoplayer.dash.**
-dontwarn androidx.media3.exoplayer.hls.**
-dontwarn androidx.media3.exoplayer.rtsp.**
-dontwarn androidx.media3.exoplayer.smoothstreaming.**

# ML Kit (the photo cut-out) finds its parts by name at runtime. R8 keeps
# those classes but drops their empty constructors, so the cut-out could
# never start in release builds.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }

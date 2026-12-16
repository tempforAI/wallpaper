# kotlinx.serialization: keep generated serializers of our API models.
-keepattributes *Annotation*, InnerClasses, Signature, Exceptions
-keep,includedescriptorclasses class com.tempforai.wallpaper.data.model.**$$serializer { *; }
-keepclassmembers class com.tempforai.wallpaper.data.model.** {
    *** Companion;
}
-keepclasseswithmembers class com.tempforai.wallpaper.data.model.** {
    kotlinx.serialization.KSerializer serializer(...);
}

# Retrofit service interface (generic signatures are needed for Page<T>).
-keep,allowobfuscation interface com.tempforai.wallpaper.data.api.WallpaperApi
-keep,allowobfuscation,allowshrinking class kotlin.coroutines.Continuation
-keep,allowobfuscation,allowshrinking class retrofit2.Response

# The live wallpaper service is referenced from the manifest only.
-keep class com.tempforai.wallpaper.wallpaper.VideoLiveWallpaperService { *; }

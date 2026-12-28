# Keep ML Kit, vision-common, face detection, barcode scanning, and dynamic component registrars intact in R8 release builds.
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**

-keep class com.google.android.gms.internal.mlkit_vision_common.** { *; }
-dontwarn com.google.android.gms.internal.mlkit_vision_common.**

-keep class com.google.android.gms.internal.mlkit_vision_face.** { *; }
-dontwarn com.google.android.gms.internal.mlkit_vision_face.**

-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-dontwarn com.google.android.gms.internal.mlkit_vision_barcode.**

-keep class com.google.android.gms.internal.mlkit_common.** { *; }
-dontwarn com.google.android.gms.internal.mlkit_common.**

-keep class com.google.android.gms.dynamite.** { *; }
-keep class com.google.android.gms.vision.** { *; }
-keep class com.google.android.odml.** { *; }
-keep class com.google.android.datatransport.** { *; }
-keep class com.google_mlkit_face_detection.** { *; }
-keep class com.google_mlkit_commons.** { *; }

-keep class com.google.firebase.components.** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }

# Keep CameraX & ML Kit native bridges
-keep class androidx.camera.** { *; }
-keep class androidx.exifinterface.** { *; }
-keepattributes Signature,*Annotation*,EnclosingMethod,InnerClasses

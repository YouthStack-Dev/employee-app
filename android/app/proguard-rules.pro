# Flutter-specific ProGuard rules for release builds

# ---- Flutter engine ----
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.plugins.**  { *; }

# ---- Firebase ----
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.firebase.**
-dontwarn com.google.android.gms.**

# ---- Google Maps / Geo ----
-keep class com.google.android.gms.maps.** { *; }
-keep class com.google.maps.** { *; }
-dontwarn com.google.android.gms.maps.**

# ---- Firebase Database (used for real-time chat/tracking) ----
-keep class com.google.firebase.database.** { *; }
-dontwarn com.google.firebase.database.**

# ---- Geolocator ----
-keep class com.baseflow.geolocator.** { *; }
-dontwarn com.baseflow.geolocator.**

# ---- Mobile Scanner (QR code) ----
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.vision.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.vision.**

# ---- URL Launcher ----
-keep class io.flutter.plugins.urllauncher.** { *; }

# ---- Connectivity Plus ----
-keep class dev.flutterconnectivityplus.** { *; }

# ---- Permission Handler ----
-keep class com.baseflow.permissionhandler.** { *; }

# ---- Shared Preferences (AndroidX) ----
-keep class androidx.preference.** { *; }

# ---- HTTP / Dio ----
-keep class retrofit2.** { *; }
-keep class okhttp3.** { *; }
-dontwarn retrofit2.**
-dontwarn okhttp3.**
-dontwarn okio.**

# ---- Keep data models used by Firebase/Firestore deserialization ----
-keep class com.mltcorporate.employeeconnect.** { *; }

# ---- Google Play Core (referenced by Flutter engine, not used by app) ----
-dontwarn com.google.android.play.core.splitcompat.SplitCompatApplication
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**

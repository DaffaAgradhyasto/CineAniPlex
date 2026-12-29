# JNI exports bind by name (Java_com_cineaniplex_libass_*); keep the names stable.
-keepclasseswithmembernames class com.cineaniplex.libass.* {
    native <methods>;
}

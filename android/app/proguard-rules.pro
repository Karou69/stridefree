# Keep only reflection/JNI metadata; direct Flutter plugin references remain shrinkable.
-keepattributes Signature,*Annotation*,InnerClasses,EnclosingMethod,Exceptions
-keepclasseswithmembers,includedescriptorclasses class * {
    native <methods>;
}
-keepclassmembers class * {
    @androidx.annotation.Keep *;
}

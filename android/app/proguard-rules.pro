# ONNX Runtime Java 层通过 JNI 按类名/方法名反射访问（OrtSession / OnnxTensor / OnnxValue 等），
# R8 混淆会把类重命名导致 JNI GetMethodID 拿到空 java_class 直接 SIGABRT 闪退。
-keep class ai.onnxruntime.** { *; }
-keep interface ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

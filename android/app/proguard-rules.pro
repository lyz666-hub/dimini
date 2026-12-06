# ML Kit 文字识别插件会引用全部语言的模型类，本应用只打包了中文模型
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# PDFBox 的 JPEG2000 解码是可选依赖（com.gemalto.jp2），项目未引入：
# R8 会因此报 missing class，忽略即可。
-dontwarn com.gemalto.jp2.**
-keep class com.tom_roush.pdfbox.** { *; }
-keep class com.tom_roush.fontbox.** { *; }

# junrar -> slf4j：release 包不需要实际日志实现
-dontwarn org.slf4j.**
-keep class org.slf4j.** { *; }
-dontwarn com.github.junrar.**
-keep class com.github.junrar.** { *; }
-dontwarn org.apache.commons.compress.**
-keep class org.apache.commons.compress.** { *; }
-dontwarn org.tukaani.xz.**
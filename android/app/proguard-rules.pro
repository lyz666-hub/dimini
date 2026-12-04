# ML Kit 文字识别插件会引用全部语言的模型类，本应用只打包了中文模型
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

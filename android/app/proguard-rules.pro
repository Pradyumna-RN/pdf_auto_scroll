# PDFBox optionally supports JPEG2000 via the Gemalto JP2 library, which is
# not bundled. The JPX filter guards its use at runtime, so the missing class
# is safe to ignore during minification.
-dontwarn com.gemalto.jp2.**

# Keep PDF text extraction intact: PDFBox/FontBox use reflection and dynamic
# dispatch internally while parsing fonts and content streams.
-keep class com.tom_roush.pdfbox.** { *; }
-keep class com.tom_roush.fontbox.** { *; }
-dontwarn com.tom_roush.**

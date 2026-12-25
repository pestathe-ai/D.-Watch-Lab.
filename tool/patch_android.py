"""Aggiunge a android/ il collegamento a Google Lens."""
import pathlib
import shutil

root = pathlib.Path(__file__).resolve().parent
app = root.parent / 'android' / 'app'
main = app / 'src' / 'main'
shutil.copy(root / 'android' / 'MainActivity.kt',
            next(main.rglob('MainActivity.kt')))
(main / 'res' / 'xml').mkdir(parents=True, exist_ok=True)
shutil.copy(root / 'android' / 'lens_paths.xml', main / 'res' / 'xml')

m = main / 'AndroidManifest.xml'
s = m.read_text()
provider = '''        <provider
            android:name=".LensFileProvider"
            android:authorities="${applicationId}.lens"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/lens_paths" />
        </provider>
    </application>'''
assert '</application>' in s and '<queries>' in s
s = s.replace('</application>', provider.lstrip(), 1)
s = s.replace('<queries>', '''<queries>
        <package android:name="com.google.android.googlequicksearchbox" />
        <package android:name="com.google.ar.lens" />''', 1)
m.write_text(s)

g = app / 'build.gradle.kts'
g.write_text(g.read_text() + '''
dependencies {
    implementation("androidx.core:core:1.13.1")
}
''')

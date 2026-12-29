# Files for schatzapp.com (call links)

Upload everything in this folder to the root of the schatzapp.com website,
keeping the folders:

- `.well-known/assetlinks.json` (Android: lets `https://schatzapp.com/call/...`
  open the installed app). Made automatically by the "Build APK" workflow from
  the release signing key.
- `call/index.html` (page shown when the app is not installed).
- `.htaccess` (sends `/call/<code>` to that page on Apache/cPanel hosting).

iOS (Universal Links) needs the Apple Team ID first; then an
`apple-app-site-association` file is added here.

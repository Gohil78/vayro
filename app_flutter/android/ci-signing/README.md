# CI signing key (public on purpose, read this)

`vayro-release.jks` + `signing.properties` sign the release APK on GitHub Actions
because the repository secrets (`ANDROID_KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`,
`KEY_ALIAS`, `KEY_PASSWORD`) are not set.

**Security caveat:** this repository is public, so anyone can read this key and
sign an APK that Android accepts as an update of Vayro. It's fine for testing
and side-loading; before a wider release:

1. Add the four secrets in GitHub → Settings → Secrets and variables → Actions,
   using the values in `signing.properties` (and `base64 -w0 vayro-release.jks`
   for `ANDROID_KEYSTORE_BASE64`). The workflow then prefers the secrets.
2. Delete this folder from the repo. Use the **same** key in the secrets, or
   phones must uninstall the app before updating.

Key: alias `vayro`, RSA 4096, valid until 2054.
Certificate SHA-256: D7:DA:EA:59:71:F9:D8:03:77:CC:A2:98:99:25:85:5D:4B:C8:21:42:7C:59:D3:71:E4:AF:A8:FA:07:2B:31:03

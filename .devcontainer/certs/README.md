# Corporate root certificates

Put your organisation's root (and intermediate) CA certificates here as PEM files (`*.crt` or `*.pem`; one file may hold several). The image trusts them before downloading anything, which is needed on networks that inspect HTTPS.

On a Mac, export every root your IT installed:

```sh
security find-certificate -a -p /Library/Keychains/System.keychain > .devcontainer/certs/corporate.pem
```

Then run **Dev Containers: Rebuild Container**. Files here other than this README are git-ignored.

<p align="left">
  <a href="./README.md">English</a> |
  <a href="./README-CN.md">简体中文</a> |
  <a href="./README-ES.md">Español</a>
</p>

# Roxum IDE

Roxum IDE is a mobile-first code editor and mini IDE for Android, built with Flutter.
It comes with a full blown alpine linux backend, Git/GitHub tooling, AI assistance, and deep customization in one app.

#### Roxum uses the powerful [code_forge](https://github.com/heckmon/code_forge) package as the editor engine.

> [!NOTE]
> This project is not a vibecoded slop, the claude in the contributors list is introduced in the PR [#76](https://github.com/heckmon/roxum-ide/pull/76).<br>
> Therefore, low effort AI PRs and LLM provider PRs are not allowed anymore.<br><br>
**For adding LLM provider, please create and publish extensions instead: see [docs](https://heckmon.github.io/roxum-ide/docs/Extension/developing-extensions/APIs/llm).**

## Availability
Currently, roxum is available in playstore and github releases only, and will be pubslished in F-droid and other app stores soon. <br>

<a href="https://play.google.com/store/apps/details?id=com.roxum">
  <img src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" height="60">
</a>

---
## Extensions

### For developing extensions, refer the [docs](https://heckmon.github.io/roxum-ide/docs/Extension/intro).
Currently, [only two](https://github.com/heckmon/roxum-core) extensions are published, which are python and C/C++ support. More extensions will be added soon.

---

## What's new in 3.0.0:
  - Replaced bundled compilers and runtimes with [Alpine linux](https://alpinelinux.org/).
  - VSCode like js/ts extension API. Create and publish your own extensions to the [roxum-registery](https://github.com/heckmon/roxum-extensions).
  - Fixed copilot auth errors and added new usage indicator.
  - Added third party AI providers via #71, #72, #73, #75, #76 and #77.
---


### Gallery

 <table>
  <tr>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/home.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag_diff.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/rt-roxum.jpg" width="100%"></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/alpine.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/mktplace.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/diag.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/accnt.jpg" width="100%"></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/explorer.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/lsp.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ai_cmpl.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/themes.jpg" width="100%"></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/git_diff.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/gguf.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/termenu.jpg" width="100%"></td>
    <td><img src="https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/term.jpg" width="100%"></td>
  </tr>
  
</table> 

---

## Build from source

Clone this repo, then:

Make sure to install necessary Flutter and Android development tools before starting.

### To run the app in an emulator or physical device:
```bash
flutter run
```

### To build the apk:
```bash
flutter build apk --release
```
This will generate the apk in the `build` directory.
---

Special Thanks ♥️
- [@MaximoMachado](https://github.com/MaximoMachado) — helped fund the Play store release.

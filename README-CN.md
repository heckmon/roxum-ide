# Roxum IDE

Roxum IDE 是一款基于 Flutter 构建、专为 Android 设计的移动优先代码编辑器和轻量级 IDE。

它集成了完整的 Alpine Linux 后端、Git/GitHub 工具、AI 辅助功能以及丰富的自定义选项。

#### Roxum 使用强大的 [code_forge](https://github.com/heckmon/code_forge) 软件包作为编辑器引擎。

> [!NOTE]
> 本项目并非由 AI 随意生成的低质量代码项目。贡献者列表中的 Claude 是通过 PR [#76](https://github.com/heckmon/roxum-ide/pull/76) 引入的。\<br>
> 因此，我们不再接受低质量的 AI 生成 PR 和 LLM 提供商集成 PR。未来将推出新的扩展 API，以便通过扩展方式添加新的 LLM 提供商。

## 可用情况

目前，Roxum 仅在 Google Play 商店和 GitHub Releases 上提供，未来将很快发布到 F-Droid 及其他应用商店。\<br>

\<a href="[https://play.google.com/store/apps/details?id=com.roxum](https://play.google.com/store/apps/details?id=com.roxum)">   \<img src="[https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png](https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png)" height="60"> \</a>

---

## 扩展

### 有关扩展开发，请参阅[文档](https://heckmon.github.io/roxum-ide/docs/Extension/intro)。

目前，[仅有两个](https://github.com/heckmon/roxum-core)扩展已发布，分别提供 Python 和 C/C++ 支持。更多扩展即将推出。

---

## 3.0.0 版本更新内容

- 使用 [Alpine Linux](https://alpinelinux.org/) 替换了内置的编译器和运行时环境。
- 新增类似 VS Code 的 JS/TS 扩展 API。你可以创建自己的扩展，并将其发布到 [Roxum 扩展注册库](https://github.com/heckmon/roxum-extensions)。
- 修复了 Copilot 身份验证错误，并新增使用情况指示器。
- 通过 PR #71、#72、#73、#75、#76 和 #77 添加了第三方 AI 提供商。

---

### 应用截图

\<table>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/home.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/home.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag_diff.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag_diff.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/rt-roxum.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/rt-roxum.jpg)" width="100%">\</td>   \</tr>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/alpine.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/alpine.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/mktplace.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/mktplace.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/diag.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/diag.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/accnt.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/accnt.jpg)" width="100%">\</td>   \</tr>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/explorer.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/explorer.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/lsp.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/lsp.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ai_cmpl.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ai_cmpl.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/themes.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/themes.jpg)" width="100%">\</td>   \</tr>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/git_diff.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/git_diff.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/gguf.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/gguf.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/termenu.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/termenu.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/term.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/term.jpg)" width="100%">\</td>   \</tr> \</table>

---

## 从源代码构建

克隆此仓库，然后按照以下步骤操作：

开始之前，请确保已安装必要的 Flutter 和 Android 开发工具。

### 在模拟器或实体设备上运行应用：

```bash
flutter run
```

### 构建 APK：

```bash
flutter build apk --release
```

APK 文件将生成在 `build` 目录中。

---

特别感谢 ♥️

- [@MaximoMachado](https://github.com/MaximoMachado) — 为 Google Play 商店版本的发布提供了资金支持。

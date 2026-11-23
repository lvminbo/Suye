# Suye

**把空间留给网页。**

Suye 是一款基于 Chromium 的 macOS 原生浏览器。平时专注浏览一个网页，需要对照内容时，拖动标签即可分屏。

## 核心体验

- **侧边标签**　集中整理标签和常用网站，阅读时可收起侧栏。将常驻图标拖到普通标签列表、网页区域或窗口外，可以从常驻网址打开新页面并保留原入口。
- **窗口外观**　默认采用半透明雾青绿，随系统切换浅色和深色。「设置 → 外观」可调整侧栏主题、背景透明度和颗粒。
- **命令栏**　按 ⌘T 或双击标签栏空白处打开。空输入显示五项建议，也可搜索已开标签、书签和历史，或输入网址。网页结果单行显示网站图标、标题和来源。按 Tab 切换到浏览器命令。
- **按需分屏**　在同一窗口同时查看最多四个网页，也可将标签拖出为独立窗口。
- **本地资料**　从受支持的浏览器导入书签和历史，重新打开 Suye 时可恢复本地标签和窗口布局。
- **网站密码**　在「设置 → 隐私与安全」导入密码 CSV 或手动保存，密码存入 macOS 钥匙串。登录 HTTPS 网站时，从「显示 → 填写网站密码…」选择账号。
- **网站权限**　网站请求访问局域网或此 Mac 上的服务时，Suye 默认询问。可在「设置 → 网站设置」按网址管理或重置权限。
- **设置备份**　在「设置 → 通用」将 Suye 设置导出为 JSON，或从备份恢复。备份包括外观、语言、快捷键、搜索引擎、网站权限、下载、自动更新和扩展开关及固定状态，与书签、历史、密码、Cookie、标签会话及扩展文件独立保存。恢复扩展设置时需已安装对应扩展。

## 系统要求

Suye 0.16 面向运行 macOS 14 或更高版本的 Apple Silicon Mac，提供简体中文和英文界面。可从 [GitHub Releases](https://github.com/lvminbo/Suye/releases) 下载安装包。

带更新服务配置的版本可通过「Suye → 检查更新…」查看新版。后台检查默认开启，可在「设置 → 通用」关闭。退出时自动安装由用户开启。旧版需手动安装一次带更新器的版本。

## 安装与发布

打开 Suye 的 `.dmg`，将左边的 Suye 图标拖入右边的「应用程序」，然后从「应用程序」打开 Suye。

在发布 Mac 上使用钥匙串里的 Developer ID Application 签名身份和已配置的 Apple 公证配置。`--notarize` 在 `dist/` 生成已签名、公证并复验过的 DMG 及 SHA-256 校验文件，发布时把两份文件一起上传。每次发布填写递增的构建号。

```sh
python3 scripts/build.py --notarize suye-notary --build-number 10
```

如果钥匙串里有多个签名身份，构建时用 `SUYE_SIGN_IDENTITY` 指定 Developer ID Application 证书。可通过 `--notarize-app dist/Suye.app` 使用现有的 Developer ID 候选构建。需要 ZIP 更新包时，为公证命令追加 `--zip`。仅在本机预览安装窗口时，可通过 `python3 scripts/build.py --dmg-app dist/Suye.app` 从已签名候选生成预览 DMG。

## 开发与反馈

从仓库根目录运行下列命令。构建需要 Xcode 或 Command Line Tools、arm64 Python 3.9+、CMake 和 Ninja。打包需要代码签名证书，自动测试需要 Node.js 22+。

```sh
python3 scripts/build.py && scripts/run.sh
scripts/test.sh
```

使用中遇到问题，请向维护者提供 Suye 版本、macOS 版本和复现步骤。打开菜单栏中的「Suye → 关于 Suye」可查看应用版本、构建号和 Chromium 版本。

## 许可证

项目代码采用 [Mozilla Public License 2.0](LICENSE)。

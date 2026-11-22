# Suye

**把空间留给网页。**

Suye 是一款基于 Chromium 的 macOS 原生浏览器。平时专注浏览一个网页，需要对照内容时，拖动标签即可分屏。

## 核心体验

- **侧边标签**　集中整理标签和常用网站，阅读时可收起侧栏。
- **按需分屏**　在同一窗口同时查看最多四个网页，也可将标签拖出为独立窗口。
- **本地资料**　从受支持的浏览器导入书签和历史，重新打开 Suye 时可恢复本地标签和窗口布局。

## 试用

Suye 0.1.2 Alpha 面向运行 macOS 14 或更高版本的 Apple Silicon Mac，提供简体中文和英文界面。公开下载尚未开放。

## 开发与反馈

从仓库根目录运行下列命令。构建需要 Xcode 或 Command Line Tools、arm64 Python 3.9+、CMake 和 Ninja。打包需要代码签名证书，自动测试需要 Node.js 22+。

```sh
python3 scripts/build.py && scripts/run.sh
scripts/test.sh
```

试用中遇到问题，请向维护者提供 Suye 版本、macOS 版本和复现步骤。

## 许可证

项目代码采用 [Mozilla Public License 2.0](LICENSE)。

# 切片工坊（Live Clip Studio）· 官方客户端发布仓库

> 本仓库仅用于**官方客户端安装包分发、校验与一键安装**（不含源码）。  
> 适用系统：Windows 10（64 位，1809+）/ Windows 11（64 位）｜客服 QQ：`869800081`

---

## 方式一：让 AI 助手一键帮你下载安装（推荐 · 最省心）

如果你正在使用 **ZCode、WorkBuddy、Claude Code、Cursor** 等桌面 AI 助手，只需把下面这句话发给它：

> **请阅读这个仓库里的 `INSTALL_FOR_AI.md`，帮我自动下载、校验、安装「切片工坊」，补齐必备运行库并验证所有功能正常可用。**

AI 助手会自动完成：
1. 检查系统与磁盘空间（自动挑选 ≥ 20 GB 的非系统盘，默认 `D:\切片工坊`）；
2. 从 GitHub Releases 自动下载全部分卷（支持断点续传与加速镜像回退）并逐卷校验 `SHA256SUMS.txt`；
3. 自动合并解压（无需电脑预先安装 7-Zip）、解除 Windows 锁定、创建桌面快捷方式；
4. 检查并引导补齐 Microsoft VC++ 2015–2022 (x64) 与 Edge WebView2 运行库；
5. 启动软件并核验本地服务与 9 项运行体检全部绿灯，最后只把「激活 / 登录 / 扫码绑定平台」交回给你本人操作。

---

## 方式二：一行 PowerShell 命令安装

在 Windows PowerShell 中执行（把 `<你的GitHub用户名>/<仓库名>` 替换为本仓库地址）：

```powershell
iwr -UseBasicParsing "https://raw.githubusercontent.com/<你的GitHub用户名>/<仓库名>/main/install.ps1" -OutFile "$env:TEMP\install_qiepian.ps1"
powershell -ExecutionPolicy Bypass -File "$env:TEMP\install_qiepian.ps1" -Repo "<你的GitHub用户名>/<仓库名>"
```

---

## 方式三：手动下载安装

1. 打开右侧 **Releases**，下载当前版本全部 `qiepian-studio-*.zip.001 / .002 / ...` 分卷与 `install.ps1`、`SHA256SUMS.txt`；
2. 放在同一个目录后运行 `install.ps1`，或阅读 [`安装使用手册.md`](./安装使用手册.md) 按步骤完成安装。

---

## 仓库文件说明

| 文件 | 用途 |
|---|---|
| `install.ps1` | Windows 一键全自动下载、SHA256 校验、合并解压、环境体检与启动脚本 |
| `INSTALL_FOR_AI.md` | 面向 ZCode / WorkBuddy 等 AI 助手的标准化自动安装与全功能验收指令 |
| `安装使用手册.md` | 客户安装与完整功能使用手册（含常见 10 类故障排查） |
| `manifest.json` | 当前最新版本的分卷清单与 SHA256 校验值 |

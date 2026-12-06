# 我的 iOSForge 私有构建仓库

## 仓库边界

本仓库只负责 GitHub Actions 构建、IPA 注入和 AuthDylib 模板，不包含宝塔服务端源码。

- 构建仓库：`guobinby/iOSForge-PrivateBuild`
- 服务端仓库：`guobinby/iOSForge-Server`
- 服务端只通过 `.env` 调用本仓库的 `build.yml`，两边不共用 Git 历史。
- 本仓库不得提交数据库配置、GitHub Token、签名证书、描述文件或服务器 `.env`。

公开的 iOSForge 项目和网页继续提供工具。要隐藏上传的源码，请把这个独立构建仓库设为 Private，并只为它授权 Token。工作台也支持公开模式：Token 自动检测到公开目标时，源码、日志、清理和产物都使用该公开仓库；私有目标则显示“私有（隐藏）”。

从零操作请打开 [完整中文教程](docs/private-build.md)，包含创建仓库、导入环境、逐项创建 Token、上传、下载、每一种删除操作、自动清理、通知、更新和故障排查。建议按教程顺序操作，不要把公开主仓库直接当作上传目标。

已经导入环境后：创建只授权这个私有仓库的 Token（Actions、Contents 读写），在 [编译工作台](https://mango6i.github.io/iOSForge/) 填写自己的账号/仓库名、实际分支和 Token，点击“检查我的仓库”。显示 Private 私有且工作流已启用后，再上传源码。手动同步清理通知另需 Issues 读写；自动更新工作流所需的 IOSFORGE_SYNC_TOKEN 单独按完整教程配置。

删除产物、删除项目、删除任务记录的范围不同；普通文件删除仍保留 Git 提交历史，已经发出的邮件也不会被撤回。每次操作先看教程和确认框中的私有仓库及路径。

空的机器人通知容器会自动关闭，GitHub 的 Closed 历史保留。想收到成功工作流邮件，还需在 GitHub 通知设置的 Actions 中取消 Failed workflows only；具体操作见中文教程。Token 检查优先返回当前仓库结果，其他仓库可按需展开，后台读取清理设置不会阻塞核验。

## Technical reference

This clean package contains only the iOSForge build environment. It does not contain user projects, tokens, certificates, artifacts, or repository history.

1. Create a new PRIVATE repository under your own personal GitHub account.
2. Extract this ZIP and upload ALL its contents to the root of that repository, including the .github folder. Do not upload the ZIP itself.
3. Enable Actions if GitHub requests it. Confirm .github/workflows/build.yml exists.
4. Create a fine-grained token for only YOUR repository: Actions and Contents -> Read and write.
5. Open https://mango6i.github.io/iOSForge/ and enter YOUR username/repository, actual branch, and token. Check repository ownership and visibility before uploading source.

Guide: https://mango6i.github.io/iOSForge/guide.html#own-repository

Automatic tool updates: after enabling Actions, Update iOSForge tools checks the trusted upstream hourly. This build-only installation updates the build environment; the shared web interface already follows the main website. Sources, products, tokens and personal cleanup settings are excluded. Local tool edits stop an update rather than being overwritten. To allow future workflow-definition updates, add a repository secret IOSFORGE_SYNC_TOKEN for only this repository, with Contents, Actions and Workflows -> Read and write. Without it, ordinary code-only updates work, but workflow updates stop with instructions. Disable this workflow in Actions to opt out. A Git clone on your own computer still needs git pull.

The web UI uses the GitHub API directly. It detects initialized writable repositories for the current Token and displays public or private visibility. Multiple eligible targets require selection. Hosting metadata alone never becomes an upload destination. Source, builds, logs, cleanup, notifications and products use the selected repository; failed checks or a visibility change stop writes rather than falling back. Choose a separate PRIVATE repository to hide source. Tokens are not stored. Private repositories reduce public exposure, but do not remove risks from untrusted source, dependencies, workflow code, credentials, collaborators, or browser extensions. GitHub Actions uses your own account's quota.

The web uploader accepts ZIP files up to 1 GiB, expanded/folder source up to 2 GiB, 100,000 files, and individual source files up to 500 MiB. Large source files are split into sub-100-MiB Git objects; large binary-heavy projects also use batched text transport. The build entrypoints verify and restore their original bytes automatically. After cloning such a source project locally, run python -m iosforge.source_parts --source-dir sources/YourProject before using it. Do not commit the restored oversized originals as ordinary Git blobs. These source-upload limits do not raise GitHub artifact, storage or API quotas.

iOS target: 15.0 or later. IPA defaults to unsigned; Theos outputs dylib/deb. Successful binaries are committed as real files directly under sources/Download/, with no outer ZIP or nested run folder. Failed builds are cleaned after notification; successful builds are retained for one hour by default and checked every ten minutes while managed builds remain. The cleanup timer stops when no managed build remains and the next uploaded build starts it again. Native Xcode projects and Theos projects are supported. Generated projects such as XcodeGen specs require their generation step before normal project discovery; merely including project.yml is not sufficient in this version.

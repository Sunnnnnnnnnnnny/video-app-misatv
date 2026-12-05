# 推到 GitHub 并出安装包

本 fork 的目标仓库（待创建）：`Sunnnnnnnnnnnny/video-app-misatv`
（GitHub 已连接，账号 `Sunnnnnnnnnnnny`，见 `~/workspace/custom-connectors/custom.github/CONNECTOR.md`）。
本文件只写命令，不含任何密钥；密钥只放在 GitHub 仓库的 Secrets 里，
不要写进文件、不要贴到聊天里。

## 1. 建空仓库

在 GitHub 上新建公开仓库 `video-app-misatv`（不要勾选 README / .gitignore /
LICENSE 初始化，空仓库即可；LICENSE 已在 fork 里）。

## 2. 推代码

```bash
cd ~/workspace/video-app-misatv
git init -b main
git add -A
git commit -m "Fork MisaTV: built-in sources, auto-update, source discovery"
git remote add origin https://github.com/Sunnnnnnnnnnnny/video-app-misatv.git
git push -u origin main
```

推上去后，上游 CI 的 `verify` 任务（格式检查 + `flutter analyze` +
单元测试）会自动跑；新增文件是按 `dart format` 风格手写的，
若格式检查失败，在本地跑 `dart format lib test tool` 后重新提交。

## 3. 配 Android 签名（发 Release 前必须做，否则 Android 任务失败）

Android 任务（`.github/workflows/build-android.yml`）要求 4 个 secret，
缺失时直接报错退出，Windows 任务不受影响：

- `ANDROID_KEYSTORE_BASE64`：release keystore 文件的 base64
- `ANDROID_STORE_PASSWORD`：keystore 密码
- `ANDROID_KEY_ALIAS`：密钥别名
- `ANDROID_KEY_PASSWORD`：密钥密码

没有现成 keystore 时先生成一个（只做一次，妥善保存）：

```bash
keytool -genkeypair -v -keystore release.jks -alias misatv \
  -keyalg RSA -keysize 2048 -validity 10000
base64 -w0 release.jks
```

把 base64 结果与三个密码 / 别名填到仓库 Settings →
Secrets and variables → Actions → New repository secret。

## 4. 打 tag 出安装包

```bash
git tag v0.1.0
git push origin v0.1.0
```

流程：`release-tag.yml` 检测到 `v*` tag 后自动创建 Release →
`release: published` 事件触发 `build.yml`（Windows）与
`build-android.yml`（Android）→ 产物挂到该 Release。

等两个任务都变绿后，到仓库 Releases 页下载：

- Windows：`MisaTV-windows-x64.zip`（解压即用，绿色版）
- Android：`MisaTV-android-arm64.apk`（arm64 全功能版）

也可以在 GitHub 仓库页直接点 Releases → 新建 Release（选一个 `v*` tag
并点 Publish），效果相同；单独补某个平台的包时用 Actions 页的
`build` workflow 手动触发并填 `release_tag`。

## 5. 注意

- 首次启动没有订阅时自动导入 28 个内置源；删掉全部订阅后重启会再次导入。
- Windows 包缺 `assets/aria2/aria2c.exe` 与 `assets/jvm/shell-real/*.jar`
  时仍可运行，只是磁力 / 加固壳源首次变慢（上游原样，见 README 运行前准备）。
- 源会失效：设置 → 内置源里有自动更新开关与立即检查更新，
  失效的源也可在设置 → 订阅里点体检后一键删除。

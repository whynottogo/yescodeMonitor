# YesCode Monitor

一个原生 macOS 菜单栏应用，用来监控 `http://api.yescode.cloud/v1/usage` 的订阅使用情况。

项目基于 SwiftUI 构建，支持浅色/深色主题、应用内查看关键额度和请求数据，并可打包为可直接运行的 `.app`。

我已经打包好了，你可以直接运行 `dist/YesCodeMonitor.app`。你也可以自己编译打包。

顶部状态栏，图标旁边可以展示本月剩余余额，也可以隐藏。

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260314125336774.png" width="30%" height="30%">

## 当前实现

- 顶部保留浅色/深色切换、显示余额开关、刷新按钮
- 最大卡片展示余额、更新时间、到期时间
- 下方四个卡片展示本日、本周、本月消费和月额度
- 设置区保留退出、API 密钥、轮询时间段、自动打开浏览器、保存设置
- 请求会访问 `http://api.yescode.cloud/v1/usage`，并自动携带 `authorization: bearer <API 密钥>`

## 余额计算

- 使用 `usage` 接口返回的 JSON 对象里的 `subscription` 字段
- 本日 / 本周 / 本月消费分别读取 `subscription.daily_usage_usd`、`subscription.weekly_usage_usd`、`subscription.monthly_usage_usd`
- 月额度读取 `subscription.monthly_limit_usd`
- 余额 = `subscription.monthly_limit_usd - subscription.monthly_usage_usd`

## 最简单使用方式

1. 打开 `https://api.yescode.cloud/home`，找到且复制密钥
2. 把 API 密钥粘贴到应用设置里的 `API 密钥` 输入框，点击“保存设置”。
3. 回到顶部点击“刷新”即可。

## 使用说明

1. 打开应用。
2. 在设置区直接填写 API 密钥并保存。
3. 应用请求 `http://api.yescode.cloud/v1/usage` 时，会自动把请求头设置为 `authorization: bearer <API 密钥>`。
4. 如果鉴权失败，并且你开启了“鉴权失败时自动打开浏览器”，应用会自动打开 `https://api.yescode.cloud/usage`。

## 本地执行

```bash
swift run
```

## 编译

```bash
swift build
```

## 打包 .app

```bash
zsh scripts/build-app.sh
open dist/YesCodeMonitor.app
```

## 运行程序

打开应用，双击 `dist/YesCodeMonitor.app` 即可。

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313205011918.png" width="30%" height="30%">

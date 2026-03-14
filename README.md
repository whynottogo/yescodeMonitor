# YesCode Monitor

一个原生 macOS 菜单栏应用，用来监控 `https://api.yescode.cloud/api/v1/subscriptions/active?timezone=Asia%2FShanghai` 的订阅使用情况。

项目基于 SwiftUI 构建，支持浅色/深色主题、浏览器扩展自动回填授权、应用内查看关键额度和请求数据，并可打包为可直接运行的 `.app`。

我已经打包好了，你可以直接运行 dist 文件夹下YesCodeMonitor即可。你也可以自己编译打包。

顶部状态栏，图标旁边可以展示本月剩余余额，也可以隐藏

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260314125336774.png" width="30%" height="30%">

## 当前实现

- 顶部保留浅色/深色切换、显示余额开关、刷新按钮
- 最大卡片展示余额、更新时间、到期时间
- 下方四个卡片展示本日、本周、本月消费和月额度
- 设置区保留扩展目录、浏览器、退出、授权令牌、轮询时间段、自动打开浏览器、保存设置
- 底部卡片信息已移除
- 浏览器扩展沿用同一套本地桥接协议，额外支持 YesCode `active` 请求

## 余额计算

- 使用 `active` 接口返回的 `data` 数组中的第 1 条数据
- 余额 = `group.monthly_limit_usd - monthly_usage_usd`

## 最简单使用方式

1. 打开https://api.yescode.cloud/usage，然后登录
2. 按 F12，打开监听器，或者右键，选择<检查>
3. 找到active 请求，复制Authorization的值，Bearer 开头的，全部复制

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260314125030255.png" width="30%" height="30%">

4. 把 Bearer 开头的字符串复制到授权令牌下面的输入框中，再点击下面的保存

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313210205828.png" width="30%" height="30%"/>

5. 滚动回到头部，点击刷新就行了

## 使用说明

1. 打开应用。
2. 点击“扩展”，加载 `browser-extension/` 目录中的扩展。
3. 点击“浏览器”，打开 `https://api.yescode.cloud/usage`。
4. 登录后进入 usage 页面，浏览器发起 `active` 请求时会自动回传 `authorization`。
5. 也可以手动把 Bearer Token 粘贴到设置区并保存。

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

打开应用，双击 dist 文件夹下YesCodeMonitor即可。

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313205011918.png" width="30%" height="30%">


## 浏览器扩展安装

1. 打开应用，双击 dist 文件夹下YesCodeMonitor即可。

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313205011918.png" width="30%" height="30%">

2. 点击应用内的“扩展”按钮，打开扩展文件夹目录。

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313204850660.png" width="30%" height="30%">

3. 在 Chrome、Arc 或 Edge 中打开扩展管理页，并开启开发者模式。也可以输入 url，例如 edge 的扩展管理页地址：edge://extensions/

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313204809129.png" width="30%" height="30%">

4. 打开开发者模式

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313204646586.png" width="50%" height="50%">

5. 点击“加载已解压的扩展程序”，选择 `browser-extension/`文件夹。

<img src="https://raw.githubusercontent.com/whynottogo/picgoRe/dev/20260313204921319.png" width="50%" height="50%">

6. 回到应用，点击“浏览器”，然后在 `api.yescode.cloud` 完成登录。
7. 当浏览器发起 `https://api.yescode.cloud/api/v1/subscriptions/active?timezone=Asia%2FShanghai` 请求时，扩展会把请求头里的 `authorization` 回传给应用。
<p align="center">
  <img src="docs/assets/inchwise-icon.png" alt="积微图标" width="128" height="128">
</p>

<h1 align="center">积微 · Inchwise</h1>

<p align="center"><b>一个原生 macOS 应用：在一处看清各平台的粉丝变化、每条作品的表现，并给作品写复盘。</b></p>

<p align="center">
  <a href="#四个页面">四个页面</a> ·
  <a href="#数据从哪里来">数据来源</a> ·
  <a href="#构建与运行">构建与运行</a> ·
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <img alt="macOS 13+ Universal" src="https://img.shields.io/badge/macOS-13%2B%20Universal-111?style=flat-square">
  <img alt="原生 AppKit" src="https://img.shields.io/badge/AppKit-原生-111?style=flat-square">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/License-MIT-111?style=flat-square"></a>
</p>

<p align="center">
  <img src="docs/assets/today.png" alt="积微「今天」页：全平台粉丝曲线、每日涨粉柱、各平台卡片与最近发布" width="100%">
</p>

积微面向在 B站、小红书、抖音、YouTube 同时发作品的创作者。它把几个账号、几个平台的数字放到同一个窗口里，按天记录下来。数据存在本机；只有你用 TikHub、DeepSeek 这些接口时，才会把查询内容（例如账号 ID、选中的文件）发给对应服务。

> 截图里的账号、作品和数字都是演示数据。

## 四个页面

| 页面 | 能做什么 |
| --- | --- |
| **今天** | 全平台粉丝总数，以及近 7 / 30 / 90 天的曲线（可切换增量或总量），曲线下方是每天的涨粉柱。各平台一张卡片，列出每个账号的粉丝数和今天的变化。页面上还有离下一个整数关口的进度，以及最近 7 天发布的作品。 |
| **排期** | 月历上标出每天发了哪些作品、每天的播放量，月初给出本月和上月的对比。点某一天可在右侧看当天的作品和粉丝变化。 |
| **复盘** | 作品按发布日分组。每条作品和同账号作品的中位数比较，给出"高于平常 / 平常 / 低于平常"的判断。可以拉取评论（含楼中楼）、关联本地成片，并按"哪里不足 / 下次怎么改"写复盘笔记。 |
| **账号** | 按品牌管理各平台账号，查看每个账号的粉丝数、近 7 天变化、更新时间和作品列表。 |

<table>
  <tr>
    <td width="50%"><img src="docs/assets/review.png" alt="复盘页：作品列表、与平常的对比、复盘笔记" width="100%"></td>
    <td width="50%"><img src="docs/assets/schedule.png" alt="排期页：月历、每天的播放和作品" width="100%"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/accounts.png" alt="账号页：品牌、平台账号和作品" width="100%"></td>
    <td width="50%"><img src="docs/assets/today-dark.png" alt="今天页的深色模式" width="100%"></td>
  </tr>
</table>

## 数据从哪里来

- **TikHub 接口**：按账号查询粉丝数、作品和公开作品链接。API Token 只存在本机钥匙串。每次请求前在本地预留 0.01 美元，每个自然月最多 50 美元；这是本机的保守上限，不是账单。账号第一次取作品时会往前翻页拉全历史（每页一次），之后只取最新一页。
- **浏览器助手**（`sidecar/`）：用你已登录的独立 Chrome 资料读取粉丝数和评论。每个品牌用一个单独的 Chrome 资料。它读到的粉丝数直接生效；如果那天你已经手动输入过，就进入"待审"。
- **手动和导入**：可以直接输入某天的粉丝数，也可以导入 CSV / JSON 粉丝报表（直接生效）。外部脚本或 Agent 用 `account snapshot add --source agent:…` 写入的粉丝数先进入"待审"，你采纳后才生效。
- **只读小组件**：可选的本地网关，把已生效的数字提供给 iPhone 小组件，访问需要令牌。

DeepSeek 工具（网页搜索、识字、转写、配音）在菜单「工具 → AI 与数据工具…」里，只有点「运行」时才调用接口，并会把你选的文字、图片、文件或音轨发给 DeepSeek。

## 构建与运行

需要 Xcode 命令行工具。在仓库根目录运行：

```bash
bash macos/build-app.sh
open dist-next/Inchwise.app
```

构建脚本会编译 arm64 + x86_64 双架构（本机缺少 x86_64 支持时只编 arm64），并在打包前运行自检。

<details>
<summary>每次刷新都要输钥匙串密码？</summary>

钥匙串按应用的签名记住「始终允许」。没有固定签名时，每次重新构建都会被当成一个新应用。可以用「证书助理 → 创建证书…」新建一张证书，名称填 `Inchwise Local Signing`，身份类型选「自签名根证书」，证书类型选「代码签名」。构建脚本找到这张证书后会自动用它签名，之后点一次「始终允许」就会一直有效。如果用这张证书签名失败（例如没允许 codesign 使用密钥），脚本会给出警告并改用临时签名，这时还会每次都问。也可以用环境变量 `INCHWISE_SIGN_IDENTITY` 指定其他签名身份（3.0 以前的 `CUTLOOM_SIGN_IDENTITY` 仍然有效）。
</details>

应用数据默认在 `~/Library/Application Support/Inchwise/`。3.1 首次正常启动会自动把旧目录搬到这里，并在旧位置留下相对符号链接供旧版继续使用。用 `--root <目录>` 启动可以在一个独立工作区里试用，不会碰到默认数据，也不会读写钥匙串。

## 命令行

应用本身也是一个命令行工具，供脚本和 Agent 使用：

```bash
APP=dist-next/Inchwise.app/Contents/MacOS/Inchwise

# 列出账号 / 记一条粉丝数（--source agent:* 进入待审）
$APP account list --json
$APP account snapshot add --account <账号 ID> --date 2026-11-22 --followers 12345 --source agent:my-script

# 只读导出：小组件汇总、账号、各账号的作品
$APP --export widget-summary
$APP --export accounts
$APP --export account-works
```

3.0 起积微不再管理内容条目，`--create-item`、`--import-video-data`、`--export agent` 等旧命令会直接报错退出。账号接口见 [docs/agent-account-api.md](docs/agent-account-api.md)，浏览器助手见 [sidecar/README.md](sidecar/README.md)。

## 测试

```bash
bash macos/test-native.sh                 # 原生应用：自检、界面检查、导出与隔离回放
(cd sidecar && npm test)                  # 浏览器助手
```

所有接口测试都用模拟的 HTTP 响应，不需要密钥，也不消耗额度。

## 来源

积微从 [dsh-media-desk](https://github.com/woniuniuniu/dsh-media-desk)（作者：蜗牛的科技笔记）演化而来，后来改写成原生 macOS 应用。原项目的 MIT 许可证保留在 [LICENSE](LICENSE)。

<p align="center"><sub><a href="LICENSE">MIT License</a></sub></p>

# 积微侧车（多品牌 Chrome / Edge 采集 · 只读小组件网关）

积微侧车使用 Node >= 22.5，无第三方 npm 依赖，可独立启动，通过 `Inchwise.app`（Windows 为 `inchwise-desktop.exe`）的 CLI 读写工作区。3.0 起它不再填写发布表单，也不再回传作品数据。

## 安全与人机边界

1. **只读不发布**：侧车只在你已登录的 Chrome / Microsoft Edge 里读取各平台创作者后台的粉丝数和作品评论，代码里没有任何发帖、点赞、评论或私信操作。
2. **多品牌浏览器 Profile 物理隔离**：
   - `example`（示例）→ 端口 `9335`（macOS: `~/Library/Application Support/Inchwise/sidecar/profiles/example`，Windows: `%APPDATA%\Inchwise\sidecar\profiles\example`）
   - `brand-b`（多账号扩展示例）→ 端口 `9336`（macOS: `~/Library/Application Support/Inchwise/sidecar/profiles/brand-b`，Windows: `%APPDATA%\Inchwise\sidecar\profiles\brand-b`）
3. **粉丝数回流**：从平台后台读到的粉丝数通过 `Inchwise account snapshot add --source browser:<profile>` 写入，直接生效；如果那天你已经手动输入过，就进入「待审」。评论写入工作区的 `comments/<账号>/<作品>.json`，在复盘页查看。
4. **只读小组件网关**：GET `/api/widget`、`/api/widget/img`、`/widget` 要求携带 `widgetToken`。数据来自 `Inchwise --export widget-summary` 导出的生效记录（`status == "active"`）。旧的 `/api/widget/code` 返回 410。

## 快速使用

将 `inchwiseBin` 留空即可自动查找桌面端可执行文件（macOS 自动探测 `dist-next/` / `dist/` 中的 `Inchwise.app` 并兼容旧版 `CutLoom.app`，Windows 自动探测已安装的 `inchwise-desktop.exe`），也可通过 `INCHWISE_BIN` 指定可执行文件路径。3.0 以前的配置名 `cutloomBin`、`cutloomRoot` 和环境变量 `CUTLOOM_BIN`、`CUTLOOM_ROOT` 仍然有效，新名字优先。

浏览器资料目录默认位于 macOS `~/Library/Application Support/Inchwise/sidecar/`、Windows `%APPDATA%\Inchwise\sidecar/`。Windows 下默认通过 CDP 协议自动探测本地 Chrome 与系统预装 Microsoft Edge（也可通过 `chromeBin` 显式指定）。

```bash
cd sidecar
cp config.example.json config.json
# 编辑 config.json：`pluginDir` 留空（内置 CDP 驱动），按需填写 `feishuWebhook` 与至少 24 位的随机 `web.widgetToken`

# 1. 按品牌分别打开专用 Chrome / Edge 扫码登录
node src/hub.mjs login --brand example
node src/hub.mjs login --brand brand-b
node src/hub.mjs doctor --brand example
node src/hub.mjs doctor --brand brand-b

# 2. 读取粉丝数，直接写入积微
node src/hub.mjs collect --brand example
node src/hub.mjs collect --brand brand-b

# 3. 拉取作品评论（可用 --work 平台:作品ID 只拉一条）
node src/hub.mjs comments --brand example

# 4. 启动只读 iPhone Scriptable 小组件网关（默认 :8787）
node src/widget-server.mjs
```

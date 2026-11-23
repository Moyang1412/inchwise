# 积微侧车（多品牌 Chrome 采集 · 只读小组件网关）

积微侧车使用 Node >= 22.5，无第三方 npm 依赖，可独立启动，通过 `Inchwise.app` 的 CLI 读写工作区。3.0 起它不再填写发布表单，也不再回传作品数据。

## 安全与人机边界

1. **只读不发布**：侧车只在你已登录的 Chrome 里读取各平台创作者后台的粉丝数和作品评论，代码里没有任何发帖、点赞、评论或私信操作。
2. **双品牌 Chrome Profile 物理隔离**：
   - `墨点实验室` → 端口 `9333` (`~/Library/Application Support/Inchwise/sidecar/profiles/modian`)
   - `莫扬` → 端口 `9334` (`~/Library/Application Support/Inchwise/sidecar/profiles/moyang`)
3. **粉丝数回流**：从平台后台读到的粉丝数通过 `Inchwise account snapshot add --source browser:<profile>` 写入，直接生效；如果那天你已经手动输入过，就进入「待审」。评论写入工作区的 `comments/<账号>/<作品>.json`，在复盘页查看。
4. **只读小组件网关**：GET `/api/widget`、`/api/widget/img`、`/widget` 要求携带 `widgetToken`。数据来自 `Inchwise --export widget-summary` 导出的生效记录（`status == "active"`）。旧的 `/api/widget/code` 返回 410。

## 快速使用

将 `inchwiseBin` 留空即可自动查找本项目 `dist-next/` 或 `dist/` 里的 `Inchwise.app`，并兼容旧版 `CutLoom.app`；配置里留着旧项目文件夹的构建路径时，也会改找本项目的构建。测试其他构建目录时，可通过 `INCHWISE_BIN` 指定可执行文件路径。3.0 以前的配置名 `cutloomBin`、`cutloomRoot` 和环境变量 `CUTLOOM_BIN`、`CUTLOOM_ROOT` 仍然有效，新名字优先。

浏览器资料目录在 `~/Library/Application Support/Inchwise/sidecar/`。3.1 首次正常启动会自动搬运，旧位置会留下相对符号链接，因此已登录的账号继续使用同一份资料。

```bash
cd sidecar
cp config.example.json config.json
# 编辑 config.json：确认 pluginDir（CDP 辅助模块所在目录）、feishuWebhook 与随机 web.widgetToken

# 1. 按品牌分别打开专用 Chrome 扫码登录
node src/hub.mjs login --brand 墨点实验室
node src/hub.mjs login --brand 莫扬
node src/hub.mjs doctor --brand 墨点实验室
node src/hub.mjs doctor --brand 莫扬

# 2. 读取粉丝数，直接写入积微
node src/hub.mjs collect --brand 墨点实验室
node src/hub.mjs collect --brand 莫扬

# 3. 拉取作品评论（可用 --work 平台:作品ID 只拉一条）
node src/hub.mjs comments --brand 墨点实验室

# 4. 启动只读 iPhone Scriptable 小组件网关（默认 :8787）
node src/widget-server.mjs
```

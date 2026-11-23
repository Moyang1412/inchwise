# 积微 Inchwise 本地 Agent 账号数据接口文档（v1）

积微（Inchwise）支持通过**纯本地 CLI** 与 **本地投递文件夹（`<root>/inbox/accounts/`）** 接收外部 Agent（如脚本、定时任务、本地分析助手）提交的分账号粉丝与核心指标快照。

下文命令里的 `Inchwise` 指应用包里的可执行文件 `Inchwise.app/Contents/MacOS/Inchwise`。

> **安全与审核边界**
> - 本接口**完全离线、纯本地运行**，不进行任何网络抓取或平台 API 请求，也不保存 Cookie、账号密码或 Token。
> - 所有来源为 `agent:<名字>` 的快照默认进入 **`pending`（待确认）** 状态：
>   - **不会**计入今天总览卡片的粉丝数、品牌汇总、趋势折线图与历史表；
>   - 在工作台「账号」页会明确展示 **Agent 名称、提交时间、将要新增或覆盖哪天的多少粉丝**；
>   - 仅当创作者在界面点击**「采纳」**后才正式转为 `active` 生效（若当天已有生效数据，会覆盖并保留旧值到 `previousValuesNote`）；点击**「拒绝」**后转为 `rejected` 丢弃。
> - 严禁静默存 `0` 或自动插值补点：任何日期、账号或数值校验失败都会直接报错退出（CLI 返回非 `0` 状态码）或将投递文件移入 `inbox/rejected/` 并附上原因说明。

---

## 一、预置账号 ID 参考

| 品牌 | 平台 | 默认显示名 | `accountId` |
| --- | --- | --- | --- |
| 墨点实验室 | B站 | 墨点实验室 | `acct_modian_bilibili` |
| 墨点实验室 | YouTube | 墨点实验室 | `acct_modian_youtube` |
| 墨点实验室 | 抖音 | 墨点实验室 | `acct_modian_douyin` |
| 墨点实验室 | 小红书 | 墨点实验室 | `acct_modian_xiaohongshu` |
| 莫扬 | B站 | 莫扬 | `acct_moyang_bilibili` |
| 莫扬 | YouTube | 莫扬 | `acct_moyang_youtube` |
| 莫扬 | 抖音 | 莫扬 | `acct_moyang_douyin` |
| 莫扬 | 小红书 | 莫扬 | `acct_moyang_xiaohongshu` |

> 自定义新增账号的 ID 可随时通过 `Inchwise --root <目录> account list --json` 获取。

---

## 二、投递文件夹接口（`<root>/inbox/accounts/`）

### 目录流转规则

- **投递入口**：`<root>/inbox/accounts/*.json`
  - 积微在**应用启动时**或点击账号页**「扫描 Agent 投递」**时自动读取该目录下的非隐藏文件。
  - 建议外部 Agent 先写入临时文件，再通过原子 `mv` / `rename` 移入 `inbox/accounts/`，避免读取到写了一半的文件。
- **校验失败**：`<root>/inbox/rejected/<原文件名>` + `<原文件名>.reason.txt`
  - 非 `.json` 文件、JSON 语法错误、缺必填字段、未知 `accountId`、日期非法、数字格式非法、`source` 未以 `agent:` 开头时，整个文件会被移至 `inbox/rejected/`，并在同目录写入 `.reason.txt` 记录具体行号/序号与失败原因（UI 也会提示）。
- **校验通过**：`<root>/inbox/processed/<时间戳>-<原文件名>`
  - 文件中所有条目的快照以 `status = "pending"` 写入 `state.json`，源文件归档至 `inbox/processed/` 防止重复投递。

### JSON 格式与字段说明

支持以下三种等价结构（推荐方式 A）：

#### 方式 A：批量对象（推荐）

```json
{
  "source": "agent:daily-collector",
  "submittedAt": "2026-11-14T10:30:00Z",
  "snapshots": [
    {
      "accountId": "acct_modian_bilibili",
      "date": "2026-11-14",
      "followers": 12450,
      "views": "38.5万",
      "likes": "12,345",
      "works": 48
    },
    {
      "accountId": "acct_modian_youtube",
      "date": "2026-11-14",
      "followers": "1.2w",
      "works": 32
    }
  ]
}
```

#### 方式 B：单条快照对象

```json
{
  "accountId": "acct_moyang_bilibili",
  "date": "2026-11-14",
  "followers": 86400,
  "views": 1250000,
  "likes": 93200,
  "works": 115,
  "source": "agent:my-script",
  "submittedAt": "2026-11-14T10:35:00Z"
}
```

#### 方式 C：快照数组（每条可自带或继承 `source`）

```json
[
  {
    "accountId": "acct_modian_douyin",
    "date": "2026-11-14",
    "followers": "2.3万",
    "source": "agent:douyin-exporter"
  }
]
```

#### 字段校验约定

| 字段 | 必填 | 格式与校验规则 |
| --- | --- | --- |
| `accountId` | 是 | 必须匹配 `state.json` 中已存在的账号 ID（也可在对象中用别名 `account`） |
| `date` | 是 | 精确到天，`YYYY-MM-DD`（支持解析兼容如 `YYYY/MM/DD` 后规范化为 `YYYY-MM-DD`） |
| `followers` | 是 | 非负整数，或字符串形式的 `"1.2万"` / `"12,345"` / `"1.2w"`；禁止小数如 `12.5`、负数、布尔值或不可解析文本 |
| `views` | 否 | 累计播放/阅读；为空或 `null` 表示未提供；非空时规则同 `followers` |
| `likes` | 否 | 累计获赞；为空或 `null` 表示未提供；非空时规则同 `followers` |
| `works` | 否 | 作品数；为空或 `null` 表示未提供；非空时规则同 `followers` |
| `source` | 是 | 投递文件夹模式下必须以 `agent:` 开头且名称非空（如 `agent:codex`） |
| `submittedAt` | 否 | ISO 8601 时间戳（缺省自动取当前时间） |

---

## 三、命令行接口（CLI）

所有命令支持 `--root <工作区目录>`（不传则使用默认工作区；**测试与开发务必传隔离的临时 `--root` 目录**），并统一返回 JSON 结果。

所有命令均支持 `--dry-run`：仅输出将**新增（`willInsert`）** 与 **覆盖（`willOverwrite`）** 的内容及校验结果，**不会对 `state.json` 做任何写入**。

### 1. 列出账号：`account list`

```bash
Inchwise --root /path/to/workspace account list --json
```

返回示例：

```json
{
  "accounts" : [
    {
      "brand" : "墨点实验室",
      "displayName" : "墨点实验室",
      "enabled" : true,
      "id" : "acct_modian_bilibili",
      "notes" : "",
      "platform" : "B站",
      "url" : ""
    }
  ],
  "count" : 8,
  "ok" : true
}
```

### 2. 录入单条快照：`account snapshot add`

```bash
# 先试跑预演（不写磁盘）
Inchwise --root /path/to/workspace account snapshot add \
  --account acct_modian_bilibili \
  --date 2026-11-14 \
  --followers 12450 \
  --views 38.5万 \
  --likes 4200 \
  --works 48 \
  --source agent:daily-bot \
  --dry-run

# 实际写入（进入 pending 待确认队列）
Inchwise --root /path/to/workspace account snapshot add \
  --account acct_modian_bilibili \
  --date 2026-11-14 \
  --followers 12450 \
  --views 38.5万 \
  --likes 4200 \
  --works 48 \
  --source agent:daily-bot
```

`--dry-run` 返回示例（若当天已有生效数据，`willOverwrite` 会带出 `existingFollowers` 与 `existingSource`）：

```json
{
  "dryRun" : true,
  "ok" : true,
  "source" : "agent:daily-bot",
  "status" : "pending",
  "willInsert" : [
    {
      "accountId" : "acct_modian_bilibili",
      "date" : "2026-11-14",
      "followers" : 12450,
      "likes" : 4200,
      "source" : "agent:daily-bot",
      "views" : 385000,
      "works" : 48
    }
  ],
  "willOverwrite" : []
}
```

### 3. 导入 CSV 或 JSON：`account import`

- **导入 JSON**（支持批量或单条，可用 `--account` 作为缺省账号，可用 `--source` 覆盖或补充来源）：

```bash
Inchwise --root /path/to/workspace account import \
  --file /path/to/payload.json \
  --source agent:batch-sync \
  --dry-run
```

- **导入 CSV**（需先在工作台「导入账号数据 CSV…」保存一套通用列映射并命名，例如 `B站导出默认映射`）：

```bash
Inchwise --root /path/to/workspace account import \
  --file /path/to/bilibili-export.csv \
  --account acct_modian_bilibili \
  --mapping "B站导出默认映射" \
  --source agent:csv-watcher \
  --dry-run
```

CSV 中个别非法行会在返回的 `invalidRows` 中标注 `lineNumber` 与 `reason` 并跳过；仅当有效行数为 `0` 时退出码为 `1`。

### 4. 导出全部快照：`account export`

```bash
Inchwise --root /path/to/workspace account export --json
# 支持按状态过滤（active / pending / rejected）：
Inchwise --root /path/to/workspace account export --json --status active
```

---

## 四、退出码与错误返回

- `0`：执行成功（或 `--dry-run` 校验通过）。
- `1`：参数缺失、账号不存在、映射不存在、日期/数字解析失败或无有效数据行；输出如下 JSON，绝不写入 `0` 值：

```json
{
  "error" : "粉丝数(--followers) 格式无效：\"abc\"，请输入整数或如 1.2万 / 12,345",
  "ok" : false
}
```

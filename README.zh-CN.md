<h1 align="center">📌 Task Widget</h1>

<p align="center"><b>让你的 AI 帮你管的 to-do list。</b><br>
你跟 AI 讲,它帮你加、帮你排、帮你打勾。<br>
Mac 萤幕上浮着一颗小小的 pill,只显示<b>现在要做的那一件事</b>。</p>

<p align="center"><a href="README.md">English</a></p>

<p align="center"><img src="docs/img/pill.png" width="340" alt="Pill:现在这件 task 和 25 分钟专注计时"></p>

<p align="center"><img src="docs/img/tour.gif" width="300" alt="面板:今天清单、编辑 task、四象限、最近改动与还原"></p>

- **截图是真的**,里面的 task 是编的。
- **30 秒先看看**,不用资料库、不用钥匙:

```bash
git clone https://github.com/serenexin/task-tracker-widget && cd task-tracker-widget/mac && swift run TaskWidget --demo
```

## 🤔 为什么做这个

- **便利贴贴不上电脑。** 书桌也没位了。
- **AI 可以帮你记 task。** 可是它们住在聊天里,你还是一直问「我现在要做什么?」
- **现在答案就在萤幕上。** 在所有 app、所有桌面、全屏视窗的上面。
- **你只需要打勾。** 无聊的部分交给 AI。

## ✨ 你会拿到什么

| | |
|---|---|
| 🤖 **AI 优先** | 面板能做的,AI 都能透过 API 做:加、改、排、打勾、删。 |
| ✍️ **也可以自己打** | 面板最下面打一行,按 return。可以标「急 / 重要」、设到期日。 |
| 🎯 **一次一件事** | Pill 显示现在这件 task 和 **25 分钟专注计时**。打勾之后下一件自己滑进来。 |
| ↩️ **可以还原** | task 和 project 的每个改动都记下改前改后,**按一下就还原**。删掉的 task 在垃圾桶留 30 天。 |
| ❓ **AI 会问你** | 不确定的时候它照样先加,附上一个问题,你在面板上回答。 |
| 🧠 **app 里面没有 AI** | 不叫任何 LLM,没有 AI 帐单。动脑的是你自己的 AI。 |
| ✈️ **离线也能用** | 上一次的清单马上显示,改动先排队,连上后补送,不会重复。 |
| 🔒 **只有你看得到** | 资料库只听你这台 Mac 上的私人 socket。除非你自己部署云端,不然什么都不会送出去。 |

<table>
<tr><th>今天清单</th><th>四象限</th><th>最近改动,可还原</th></tr>
<tr>
<td><img src="docs/img/today.png" width="250" alt="今天清单"></td>
<td><img src="docs/img/quadrant.png" width="250" alt="四象限"></td>
<td><img src="docs/img/activity.png" width="250" alt="最近改动与还原按钮"></td>
</tr>
</table>

## 🙋 适合我吗?

- ✅ **适合**:你用 Mac(macOS 14 以上),愿意在 Terminal **贴一行指令**,或者你有一个可以帮你跑指令的 AI。
- ✅ **适合**:你本来就整天跟 AI 讲话,想把 task 从聊天里搬到萤幕上。
- ⚠️ **先知道**:面板上的字是**中文**(今天 / 象限 / 还原),task 标题你爱打什么语言都可以。
- ❌ **还没有**:Windows、iPhone、团队共用、重复的 task。

## 🚀 安装

### 最简单:叫你的 AI 装

把这段贴给 **Claude Code**(或任何能在你 Mac 上跑指令的 AI):

```text
Clone https://github.com/serenexin/task-tracker-widget into ~/task-tracker-widget.
It needs Homebrew, Xcode's command line tools (check with: xcode-select -p), deno and postgresql@16.
Install whatever is missing, then run ./scripts/install-local.sh and ./scripts/connect-agent.sh inside it.
When both say done, add a task called "Try Task Widget" to my list.
```

Pill 会出现在萤幕上,过几秒你的第一件 task 就带着 🤖 出现。

### 自己装:三行指令

**先要有 [Homebrew](https://brew.sh)。** 然后:

1. **工具**(Xcode 的 command line tools 里面有 Swift;前半段只在你还没装的时候才会叫你装):

```bash
xcode-select -p >/dev/null 2>&1 || xcode-select --install; brew install deno postgresql@16
```

2. **Widget 本体:**

```bash
git clone https://github.com/serenexin/task-tracker-widget ~/task-tracker-widget && cd ~/task-tracker-widget && ./scripts/install-local.sh
```

3. **接上你的 AI:**

```bash
./scripts/connect-agent.sh
```

**第 2 步做了什么**

- **把面板装到** `~/Applications/Task Widget.app`
- **建一个私人资料库**,只听 unix socket,不开任何网络端口
- **启动 API**:`http://127.0.0.1:8787`,只有这台 Mac 连得到
- **把面板的钥匙放进 Keychain**,不会印出来
- **三样都设成开机自动启动**

**第 3 步做了什么**

- **帮你的 AI 做一把钥匙**,存在 `~/.config/task-widget/agent.key`,只有你读得到,不会印出来
- **把 skill 装到** `~/.claude/skills/task-widget/`,Claude Code 就知道每一个指令怎么叫

## 💬 怎么用

直接跟你的 AI 讲:

| 你讲 | 会发生什么 |
|---|---|
| 「今天要做 slides、review 稿子、录一支影片」 | 面板上出现三件 task |
| 「帮我排今天」 | AI 看完所有没做的,挑出今天的清单 |
| 「slides 做完了」 | 它帮你打勾,下一件滑进 pill |
| 「我现在要做什么?」 | 看 pill,就是那一件。 |

然后选一件,按 **start**,你就有 25 分钟只做这一件事。

- 你在电脑前的时候,两边的改动**大约 3 秒内**互相看得到。10 分钟没碰键盘滑鼠,面板会先休息,你一回来就补上。
- AI 碰过的 task 会带一个 🤖。

## 🤖 用别的 AI

Skill 就是一个纯文字档:[`skill/task-widget/SKILL.md`](skill/task-widget/SKILL.md)。**只要能发 HTTP 的 AI** 都能照着做。

- **AI 在同一台 Mac 上:** 把那个档给它。地址和钥匙在 `~/.config/task-widget/`。
- **AI 在别的地方**(聊天 app、服务器):把 API 放上云端(下面),做一把钥匙,两样都放进你 AI 的密码保险库。钥匙不要贴进聊天。

```bash
./scripts/keys.sh create my-agent agent
```

- **有两种身份:** `owner`(面板前的你)和 `agent`。用哪把钥匙,改动纪录就写是谁做的。
- **钥匙只印一次。** 直接接进它要住的地方,不要贴进聊天。
- **钥匙不会过期。** 用 `./scripts/keys.sh list` 看,要作废就跑 `./scripts/keys.sh revoke <id>`。

## ☁️ 云端(选用,免费)

只有当你的 AI 不住在你的 Mac 上才需要。步骤、安全设计、测试和已知限制写在[英文说明](README.md#️-cloud-optional-free)。

## ❓ 常见问题

- **我的 task 会被送去哪里吗?** 不会。本机安装的话全部留在你的 Mac。
- **可以配哪个 AI?** 任何能发 HTTP 的 AI。Claude Code 装了 skill 就直接能用。
- **没有 AI 可以用吗?** 可以,自己在面板上打字。AI 是好玩的部分,不是必须。
- **日期或时间不对?** 安装时 API 用你 Mac 的时区,面板跟着 API 走,所以两边永远一致。换了时区之后再跑一次 `./scripts/install-local.sh`。
- **怎么移除?** 看[英文说明的 Questions](README.md#-questions)最后一条。

## 📄 授权

[MIT](LICENSE)。随便用、随便改、随便分享。

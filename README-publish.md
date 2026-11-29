# publish 分支

`publish` 分支 = 官方 [gfwlist/gfwlist](https://github.com/gfwlist/gfwlist) 的 master + 自定义规则，
由 `build-publish.sh` 生成，可直接作为 GFWList 订阅地址使用。

## 订阅地址

```
https://raw.githubusercontent.com/uglykitty/gfwlist/publish/gfwlist.txt
```

## 文件说明

| 文件 | 说明 |
|---|---|
| `custom-domains.txt` | 自定义规则，每行一条 GFWList 规则；空行和以 `!` 开头的注释行会被忽略 |
| `build-publish.sh` | 快进 master 到官方 master、合并自定义规则、生成 `gfwlist.txt` 并提交到 `publish` |
| `list.txt` | 官方 `list.txt` 加上自定义规则（包在 `Custom List Start/End` 分段之间，插在 EOF 注释行之前，已存在的规则会跳过） |
| `gfwlist.txt` | 由 `list.txt` 加上校验和后 base64 编码生成，即订阅内容 |
| `README-publish.md` | 本说明 |

除以上文件外，其余内容均与官方 master 一致，请勿直接在 `publish` 上修改其他文件，下次构建会被覆盖。

## 用法

添加或修改自定义规则：

```bash
git checkout publish
vim custom-domains.txt            # 例如添加一行 ||example.com
git commit -am "Add example.com"
./build-publish.sh --push
```

仅同步官方最新规则：

```bash
./build-publish.sh --push
```

不带 `--push` 时只更新本地分支。在 `publish` 上运行前，先提交自定义规则等工作区改动。

## 同步与发布历史

1. 从官方仓库拉取更新，将本地 `master` 快进到上游版本。
2. 在临时 worktree 中将 `publish` rebase 到更新后的 `master`。遇到 `list.txt` 或 `gfwlist.txt` 冲突时，取 `master` 的版本。其他冲突会中止同步，本地 `publish` 指针保持原位。
3. 从 `master` 的完整文件树开始，加入发布脚本、说明和 `custom-domains.txt`。将新规则追加到 `list.txt`，再以 `master` 提交时间生成校验和与 Base64 订阅文件 `gfwlist.txt`。
4. 改写本地 `publish`，使它只领先 `master` 两个提交。第一个提交保存发布配置，第二个保存规则和订阅产物。结果相同时复用已有提交。
5. 指定 `--push` 时普通推送 `master`，并使用 `--force-with-lease` 更新远端 `publish`。远端 `publish` 在同步期间发生变化时，Git 会拒绝覆盖。

可以用以下命令确认提交数和订阅内容：

```bash
git rev-list --left-right --count master...publish  # 预期为 0 和 2
git log --oneline master..publish
git show publish:gfwlist.txt | openssl base64 -d
```

## 手工处理 rebase 冲突

在手工将 `publish` rebase 到本地 `master` 时，如果两个列表中的任意一个发生冲突，可以运行：

```bash
./build-publish.sh --continue-rebase
```

脚本会采用 `master` 中对应的文件，然后执行 `git rebase --continue`。手工 rebase 完成后，再运行常规构建合入自定义规则并重建订阅。

## 环境变量

| 变量 | 默认值 | 说明 |
|---|---|---|
| `UPSTREAM_URL` | `https://github.com/gfwlist/gfwlist.git` | 官方仓库地址 |
| `UPSTREAM_BRANCH` | `master` | 官方分支 |
| `REMOTE` | `origin` | 推送目标（自己的 fork） |
| `PUBLISH` | `publish` | 发布分支名 |
| `MASTER` | `master` | 跟随官方的本地/远程 master 分支名，也是 publish 的基础 |
| `CUSTOM` | `custom-domains.txt` | 自定义规则文件 |

## 测试

以下用例在临时 worktree、临时分支和本地裸仓库中进行，不会改动正在使用的工作区、
`master`、`publish`，也不会推送到 `origin`。在仓库根目录执行。

准备（`tmp-pub` 代替 `publish`，`tmp-master` 代替 `master`，裸仓库代替 `origin`）：

```bash
R=$(pwd) T=$(mktemp -d)
git fetch -q https://github.com/gfwlist/gfwlist.git master
git branch -f tmp-master FETCH_HEAD
git branch -f tmp-pub publish
git init -q --bare "$T/remote.git"
git worktree add -q "$T/wt" tmp-pub
cd "$T/wt"
git submodule update -q --init apollyon
export PUBLISH=tmp-pub MASTER=tmp-master REMOTE="$T/remote.git"
```

测试尚未提交的脚本时，把修改后的脚本复制到临时 worktree 并提交，再执行用例。

| 场景 | 操作 | 预期结果 |
|---|---|---|
| 同步与重新生成 | `./build-publish.sh` | `tmp-pub` 只领先 `tmp-master` 两个提交 |
| 增加自定义规则 | 修改并提交 `custom-domains.txt` 后执行 `./build-publish.sh` | `list.txt` 和解码后的 `gfwlist.txt` 均包含新规则，仍只领先两个提交 |
| 重复运行 | 再次执行 `./build-publish.sh` | 文件和基底相同时不改变提交 ID |
| 推送 | `./build-publish.sh --push` | 裸仓库中的 `tmp-master`、`tmp-pub` 与本地一致 |
| 未知参数 | `./build-publish.sh --bogus` | 输出用法并以退出码 1 结束 |

检查命令：

```bash
echo $?                                   # 上一条命令的退出码
git rev-list --left-right --count tmp-master...tmp-pub
git log --format='%h %p %s' -3 tmp-pub    # 提交及其父提交
git --git-dir="$REMOTE" log --oneline -1 tmp-master tmp-pub
```

清理：

```bash
cd "$R"
git worktree remove --force "$T/wt"
git branch -D tmp-pub tmp-master
rm -rf "$T"
unset PUBLISH MASTER REMOTE
```

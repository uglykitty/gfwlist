# publish 分支

`publish` 分支 = 官方 [gfwlist/gfwlist](https://github.com/gfwlist/gfwlist) 的 master + 自定义规则，
由 `build-publish-from-config.sh` 生成，可直接作为 GFWList 订阅地址使用。

## 订阅地址

```
https://raw.githubusercontent.com/uglykitty/gfwlist/publish/gfwlist.txt
```

## 文件说明

| 文件 | 说明 |
|---|---|
| `custom-domains.txt` | 自定义规则，每行一条 GFWList 规则；空行和以 `!` 开头的注释行会被忽略 |
| `build-publish-from-config.sh` | 使用本地 `publish-config` 的已提交配置生成 `publish` |
| `amend-publish-config.sh` | 核对当前配置分支，将已跟踪文件的改动并入现有配置提交 |
| `update-publish.sh` | 依次修订配置、同步官方 `master` 并生成 `publish`，可选推送 |
| `sync-upstream-master.sh` | 同步本地 `master`，并将当前配置分支 rebase 到 `master` |
| `list.txt` | 官方 `list.txt` 加上自定义规则（包在 `Custom List Start/End` 分段之间，插在 EOF 注释行之前，已存在的规则会跳过） |
| `gfwlist.txt` | 由 `list.txt` 加上校验和后 base64 编码生成，即订阅内容 |
| `README-publish.md` | 本说明 |

除以上文件外，其余内容均与官方 master 一致，请勿直接在 `publish` 上修改其他文件，下次构建会被覆盖。

## 分支关系

`master` 跟随官方上游。`publish-config` 在 `master` 上保留一个配置提交，`publish` 再领先一个订阅生成提交。所有配置和自定义规则都在 `publish-config` 上修改。

## 修改规则并生成订阅

```bash
git switch publish-config
# 编辑 custom-domains.txt
./update-publish.sh
```

`update-publish.sh` 先用 `git commit --amend --no-edit --all` 修订配置提交，再同步官方 `master`、将配置分支 rebase 到更新后的 `master`，最后生成本地 `publish`。已跟踪文件的改动会自动纳入，新文件需先用 `git add` 暂存。脚本在任一步失败时停止。

开始前，脚本为本地 `master`、`publish-config` 和 `publish` 建立临时备份。失败时恢复三个本地分支、暂存区和已跟踪文件的改动，并保留备份供检查。全部成功后会删除本次备份。

## 只同步上游规则

工作区没有配置改动时，直接运行同步和生成脚本。这样无需先修订配置提交。

```bash
git switch publish-config
./sync-upstream-master.sh
./build-publish-from-config.sh
```

默认要求当前分支是 `publish-config`。可用 `CONFIG` 指定其他配置分支。只更新本地 `master` 时，运行 `./sync-upstream-master.sh --fetch-only`。

配置已提交时，可以单独运行 `./build-publish-from-config.sh` 生成本地订阅。脚本将自定义规则合入 `list.txt`，再以配置分支与 `master` 的共同基点的提交时间生成校验和和 Base64 订阅文件 `gfwlist.txt`。

## 验证并推送

先确认本地提交数和订阅内容。

```bash
git rev-list --left-right --count master...publish-config  # 同步后为 0 和 1
git rev-list --left-right --count publish-config...publish # 生成后为 0 和 1
git log --oneline master..publish
git show publish:gfwlist.txt | openssl base64 -d
```

修改配置后，要在同一次运行中生成并推送订阅，可以使用以下命令。

```bash
./update-publish.sh --push
```

脚本在修订前记录远端分支的位置，生成成功后使用 `--atomic` 和显式的 `--force-with-lease` 一起推送 `publish-config` 和 `publish`。如果任一远端分支在此期间被更新，两个分支的推送都会被拒绝。需要让 fork 的 `master` 也跟上官方基线时，可单独运行 `git push origin master`。

如果 `git branch -r` 看不到远端配置分支，用 `git remote set-branches --add origin publish-config` 将它加入拉取范围，再运行 `git fetch origin`。

## 环境变量

| 变量 | 默认值 | 说明 |
|---|---|---|
| `UPSTREAM_URL` | `https://github.com/gfwlist/gfwlist.git` | 官方仓库地址 |
| `UPSTREAM_BRANCH` | `master` | 官方分支 |
| `CONFIG` | `publish-config` | 本地配置分支名 |
| `PUBLISH` | `publish` | 发布分支名 |
| `MASTER` | `master` | 跟随官方上游的本地分支名 |

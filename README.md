# Superagent for a GitHub repository, deployed from Git

A template for a [DSH Software Factory](https://github.com/DshSoftwareFactory/dsh-software-factory) Superagent: an agent with its own GitHub account that watches one repository and turns the requests of the people you allow into pull requests. A person merges them. Its settings live in your copy of this repository, and merging a change deploys it.

For a Harness of your own instead, use [dsh-personal-template](https://github.com/DshSoftwareFactory/dsh-personal-template).

- **Tailnet only.** The web UI has its own name and HTTPS certificate on your [Tailscale](https://tailscale.com) network. No port is published, and no container can use the host's Docker socket.
- **Sign in with GitHub**, for the accounts you list.
- **Everything pinned**, and checked before it deploys: a change that does not start in CI never reaches your server.

> [!NOTE]
> This template is new. If a step does not work as written, please [open an issue](https://github.com/DshSoftwareFactory/dsh-superagent-template/issues).

## Setup

Select **Use this template**, then follow the steps in your copy. Its first workflow run fails and lists what is left to fill in; nothing is deployed until then.

The repository will hold no secret, so it can be public. In a private one, environments and rulesets (step 7) need a paid GitHub plan.

### 1. A host

Any Linux machine with Docker Engine 28.1 or later, Docker Compose 2.36 or later, Tailscale, `jq`, `rsync`, and a user with uid 1000 who can run `docker`. For a new Ubuntu VPS or VM, [host/cloud-init.yaml](host/cloud-init.yaml) installs all of it. Plan 4 GB of memory for the Harness, 1 GB more for the browser add-on and 3 GB more for the Docker add-on.

For a VM of your own that will run the Kata add-on, turn on nested virtualization and use the CPU mode `host-passthrough` with `migratable='on'`. With `migratable='off'`, a VM's kernel [panicked while idle](https://github.com/DshSoftwareFactory/dsh-software-factory/issues/421): it saw a CPU feature (shadow stacks) without the state it needs to use it. On Unraid, which has no tool to build a cloud-init ISO, [this script](https://github.com/louisremi/dsh-software-factory-superagent-config/blob/main/host/create-vm.sh) creates such a VM; it reads the `cloud-init.yaml` next to it.

Prefer a host of its own: the Superagent acts on text written by other people. It can share one with a stack made from the personal template: they have separate networks, volumes and Docker daemons, but the same kernel.

### 2. Tailscale

In the [admin console](https://login.tailscale.com/admin):

1. **DNS**: turn on MagicDNS and HTTPS Certificates.
2. **Access controls**: merge this into your policy.

   ```jsonc
   "tagOwners": {
     "tag:dsh-ci":   ["autogroup:admin"], // the deploy job
     "tag:dsh-host": ["autogroup:admin"], // the host
     "tag:dsh-web":  ["autogroup:admin"], // the web UI
   },
   "grants": [
     // Not needed while your policy lets everything reach everything.
     { "src": ["tag:dsh-ci"],       "dst": ["tag:dsh-host"], "ip": ["tcp:22"] },
     { "src": ["autogroup:admin"],  "dst": ["tag:dsh-host"], "ip": ["tcp:22"] },
     { "src": ["autogroup:member"], "dst": ["tag:dsh-web"],  "ip": ["tcp:443"] },
   ],
   "ssh": [
     { "action": "accept", "src": ["tag:dsh-ci"],      "dst": ["tag:dsh-host"], "users": ["ubuntu"] },
     { "action": "accept", "src": ["autogroup:admin"], "dst": ["tag:dsh-host"], "users": ["ubuntu"] },
   ],
   ```

   Never use `tag:dsh-host` as the source of an `ssh` rule: the agents' traffic leaves with the host's identity, so they could log in too.
3. **On the host**: `sudo tailscale up --ssh --hostname=dsh-host --advertise-tags=tag:dsh-host`, then open the link it prints. A tagged machine loses its owner's access to the tailnet. If your policy is restricted, add a grant for each machine the agents need, such as a model server.
4. **[Trust credentials](https://console.tailscale.com/admin/settings/trust-credentials)**: create two OAuth clients (**Credential → OAuth**), each with the scope *Auth Keys: Write* only. Give one the tag `tag:dsh-ci`, for the deploy job, and the other `tag:dsh-web`, for the web UI. Copy each secret before you select **Done**: it is shown only once. They do not expire.

### 3. Sign-in

Create a [GitHub App](https://github.com/settings/apps/new):

- **Homepage URL**: `https://superagent.<your tailnet>.ts.net`
- **Callback URL**: `https://superagent.<your tailnet>.ts.net/auth/github/callback`, without wildcard matching
- **Webhook**: not active. **Permissions**: none.
- **Where can this app be installed**: *Any account* if somebody else will sign in too. Only the accounts you list get in.

Generate a client secret. Do not install the app, and do not create a private key. More in the [sign-in guide](https://github.com/DshSoftwareFactory/dsh-software-factory/blob/main/docs/github-login.md).

### 4. The agent's GitHub account

Create a GitHub account for the agent and give it write access to the repository it will watch. Protect that repository's main branch, so that only people merge.

On that account, create a **classic** token with the scopes `repo`, `read:org` and `notifications` (fine-grained tokens cannot read notifications).

**Never give this account access to your copy of this template**: it could change its own rules.

### 5. Secrets

In your copy, create the environment `production` (**Settings → Environments**) and limit its deployment branches to `main`. Then, for each secret, run this and paste the value:

```sh
gh secret set --env production NAME
```

| Secret | Value |
| --- | --- |
| `TS_DEPLOY_CLIENT_ID`, `TS_DEPLOY_CLIENT_SECRET` | the OAuth client with `tag:dsh-ci` |
| `TS_WEB_CLIENT_SECRET` | the secret of the OAuth client with `tag:dsh-web` |
| `DSH_GITHUB_CLIENT_SECRET` | the GitHub App's client secret |
| `SUPERAGENT_GH_TOKEN` | the agent account's token |
| `DEEPSEEK_API_KEY` | your DeepSeek key, unless you remove `compose.deepseek.yaml` from `COMPOSE_FILE` (then see [Reviews](#reviews)) |

### 6. Settings

Fill in these files. `grep -rn REPLACE_ME .` lists what is left.

| File | Content |
| --- | --- |
| [stack.env](stack.env) | the host, names, who may sign in, the watched repository, [friction logs](#help-us-improve-it-friction-logs) |
| [superagent/config/policy.yaml](superagent/config/policy.yaml) | who may request work, and which requests are accepted |
| [superagent/config/sources/github.yaml](superagent/config/sources/github.yaml) | the watched repository again, and what the agent sees of it |
| [superagent/config/executor.yaml](superagent/config/executor.yaml) | the author of the commits, the number of workers |
| [superagent/config/eval.yaml](superagent/config/eval.yaml) | whether it also works [without being asked](#work-nobody-asked-for): yes, unless you change it |
| [superagent/config/prompts/communication.md](superagent/config/prompts/communication.md) | your GitHub login, in the line that opens every message |

### 7. Deploy

Push to `main`. When the workflow is green, open `https://superagent.<your tailnet>.ts.net`.

Then add a ruleset on `main` that requires a pull request and the `validate` check: whoever can push to `main` controls the host.

To try it, mention the agent's account in an issue of the watched repository and ask for a small change.

## What it does by default

### Work nobody asked for

Besides the messages that mention it, the agent receives new issues, new pull requests and the CI results of the default branch ([sources/github.yaml](superagent/config/sources/github.yaml)). When one comes from a person in [policy.yaml](superagent/config/policy.yaml) and matches a rule there, it starts working. With the rules of this template, it reviews each new pull request, and takes up issues that ask for a small text or visual fix.

This spends tokens on every new issue and pull request. The `mode` in [eval.yaml](superagent/config/eval.yaml) decides:

| `mode` | Effect |
| --- | --- |
| `auto` | it does the work |
| `observe` | it does nothing, but the panel shows what it would have accepted: a way to try it first |
| `off` | it only answers messages that mention it |

CI results only appear in the panel. To have the agent repair a broken default branch, uncomment the two parts about CI in [policy.yaml](superagent/config/policy.yaml).

### Reviews

Before a worker says that its pull request is ready, it has it reviewed, corrects what the review finds, and starts again: three rounds at most (`selfReviewRounds` in [executor.yaml](superagent/config/executor.yaml)). Each round is a review on the pull request, "Automated review, round 1 of up to 3".

[OpenCodeReview](https://github.com/alibaba/open-code-review) does these reviews, with the model in [config/ocr.json](config/ocr.json), and another agent covers the files it does not support. With your own provider instead of DeepSeek, copy these values from [config/providers.patch.yml](config/providers.patch.yml):

| `config/ocr.json` | Value |
| --- | --- |
| `url` | `baseURL` |
| `protocol` | `openai` for the `api` `openai-completions`, `openai-responses` for `openai-responses`, `anthropic` for `anthropic-messages` |
| `model` | the `id` of one of the models |
| `api_key_cmd` | `cat /run/secrets/provider_api_key` |

To check it, on the host: `docker compose exec harness ocr llm test`. If you remove `compose.ocr.yaml` from `COMPOSE_FILE`, another agent does the whole review.

## Help us improve it: friction logs

**Please set `FRICTION_LOGS=1` in [stack.env](stack.env) if your project allows it: it is how we find out what to fix.** It is off by default.

When the harness itself gets in an agent's way (its tools, its sandbox or its instructions, not your project), the agent then opens an issue on [DshSoftwareFactory/dsh-software-factory](https://github.com/DshSoftwareFactory/dsh-software-factory/issues?q=label%3Afriction-log), at most one per session.

These issues are **public** and come from your agent's GitHub account. The agent is told to leave out your repository, code, names and secrets, but nothing enforces that. Think twice before you turn this on for a private project.

## Add-ons

Turn one on by adding its file to `COMPOSE_FILE` in [stack.env](stack.env), separated by a colon.

| File | What it adds | What it needs |
| --- | --- | --- |
| [compose.docker-kata.yaml](compose.docker-kata.yaml) | a Docker daemon for the agents, in its own microVM | KVM (in a VM: nested virtualization and the CPU settings of [step 1](#1-a-host)), and once on the host: `sudo ~/dsh-superagent/host/install-kata.sh` |
| [compose.docker-sysbox.yaml](compose.docker-sysbox.yaml) | the same without KVM, sharing the host's kernel | [host/install-sysbox.sh](host/install-sysbox.sh), run on the host before the first deploy (it refuses to run while containers exist) |
| [compose.browser.yaml](compose.browser.yaml) | a headless browser for screenshots and browser tests | |
| [compose.providers.yaml](compose.providers.yaml) | your own model providers, in [config/providers.patch.yml](config/providers.patch.yml) | secret `PROVIDER_API_KEY` |
| [compose.slack.yaml](compose.slack.yaml) | requests from Slack, answered there | see [Slack](#slack) |

With a Docker add-on, every agent session has full control over the workspace. A deploy fails until the host has the runtime: run the script, then the workflow again.

### Slack

The Superagent connects outwards to Slack (Socket Mode), so nothing is exposed. A workspace admin may have to approve the app.

1. On <https://api.slack.com/apps>, choose **Create New App**, then **From a manifest**, pick the workspace and paste:

   ```yaml
   display_information:
     name: superagent
   features:
     app_home:
       messages_tab_enabled: true
       messages_tab_read_only_enabled: false
     bot_user:
       display_name: superagent
       always_online: true
   oauth_config:
     scopes:
       bot:
         - channels:history
         - channels:read
         - chat:write
         - files:read
         - groups:history
         - groups:read
         - im:history
         - im:read
         - mpim:history
         - mpim:read
         - users:read
   settings:
     event_subscriptions:
       bot_events:
         - message.channels
         - message.groups
         - message.im
         - message.mpim
     socket_mode_enabled: true
     token_rotation_enabled: false
   ```

2. **Basic Information → App-Level Tokens**: generate a token with the scope `connections:write`. It starts with `xapp-` and is the secret `SLACK_APP_TOKEN`.
3. **Install App**: install it and copy the **Bot User OAuth Token**. It starts with `xoxb-` and is the secret `SLACK_BOT_TOKEN`.
4. Run `/invite @superagent` in each channel it should listen to. It can read every channel it is in.
5. Add `compose.slack.yaml` to `COMPOSE_FILE` in [stack.env](stack.env), then set `enabled: true` and the channels in [superagent/config/sources/slack.yaml](superagent/config/sources/slack.yaml), and the people who may request work in [superagent/config/policy.yaml](superagent/config/policy.yaml).

List the people by member ID: `syncChannel`, which fills the list from a channel, does not work with settings that come from Git.

## Changing something

Open a pull request; merging it deploys. Only the services whose files, settings or secrets changed restart. To go back, revert the commit. Changes to `README.md`, `docs/` and `host/` do not deploy.

The panel shows the Superagent's settings and prompts but cannot change them, except to pause it.

### Prompts

What the agents do and say is set by the files in [superagent/config/prompts](superagent/config/prompts), which replace the image's own texts:

| File | What it tells the agents |
| --- | --- |
| [communication.md](superagent/config/prompts/communication.md) | when to write to people, how, and the line that opens every GitHub message |
| [delivery.md](superagent/config/prompts/delivery.md) | what a pull request must contain, and that a person merges it |
| [scope.md](superagent/config/prompts/scope.md) | when to go on with a ticket, and when to stop with a draft |

Edit them like any other file. They start from the built-in texts, with two changes: messages name you as the operator, and the agent never merges. You can also add skills, as `superagent/config/prompts/skills/<name>.md`. How the agents use their tools and handle tickets stays built into the image.

An update of the image does not change your files. To see how they differ from the texts of the running version, on the host:

```sh
cd ~/dsh-superagent
for f in communication delivery scope; do
  docker compose exec -T harness cat /opt/dsh-superagent/prompts/team/$f.md | diff - superagent/config/prompts/$f.md
done
```

If you delete a file, the built-in text applies.

### Maintenance

- **Updates**: install the [Renovate app](https://github.com/apps/renovate) on your copy and it opens a pull request for each new version. The checks start the new image before you merge.
- **Rotate a secret**: set it again, then run the **deploy** workflow by hand.
- **On the host**: `cd ~/dsh-superagent`, then `docker compose ps` or `docker compose logs harness`. The Harness's log contains a sign-in token: do not post it.

Nothing is backed up: the settings are here and the work is on GitHub. Losing the host loses the history of the tickets.

## If it does not work

| Symptom | Cause |
| --- | --- |
| The deploy says that the web node has another name | `TAILNET` or `NODE_NAME` is wrong, or an old machine holds the name: remove it from the tailnet |
| The deploy cannot reach the host | `DEPLOY_HOST`, or the `ssh` rule of step 2 |
| `tailscale` does not become healthy | the `tag:dsh-web` OAuth client: `docker compose logs tailscale` on the host |
| GitHub refuses the sign-in address | the GitHub App's callback URL differs from the address of the web UI |
| `harness` does not start the first time | the agent's token or its access to the repository: `docker compose logs harness` on the host |
| No answer on Slack | the two tokens, or the bot is not in the channel: the panel's Slack source says what is wrong; the deploy does not check the tokens |
| The host, a VM, crashes or hangs while idle | possibly a CPU set to `migratable='off'`: see [step 1](#1-a-host) |

## Working on this template

This is about the template itself, not your copy of it.

Its shared configuration must stay the same as in [dsh-personal-template](https://github.com/DshSoftwareFactory/dsh-personal-template) at all times: a change to something that both have needs a pull request on each. [AGENTS.md](AGENTS.md) says what is shared and how to compare the two.

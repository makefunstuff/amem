# amem

Local, project-scoped memory for coding agents, written in Zig.

Save a decision in one coding agent and recall it from another in the same project. Each machine has a local SQLite notebook. Keyword search works immediately. A small optional model adds offline semantic search. Two computers can sync over SSH.

The executable needs SQLite with FTS5. It runs without a language runtime, inference service or API key.

## Build and test

Use Zig 0.15.2 or 0.16.0, Git, Make, and system SQLite with its development headers. On macOS, install the Xcode command line tools. On Linux, install your distribution's SQLite development package.

~~~sh
make
make test
make install
export PATH="$HOME/.local/bin:$PATH"

amem scope
amem add "The release build runs from the engine directory."
amem search release
amem recent
amem status
~~~

The install target replaces `~/.local/bin/amem`. The tests use temporary homes and synthetic data. With the optional model installed, they also check that a query can find an entry without any matching keywords.

## Connect agents

Install `jq` for the setup script. Preview the changes first. Select only the agents you use.

~~~sh
./install.sh claude codex pi agy
./install.sh --apply claude codex pi agy
~~~

Restart the selected clients. In Codex, review the four commands ending in `amem hook codex` under `/hooks`. The installer never approves hooks. Pi also supports `/reload`.

| Installer argument | Integration |
|---|---|
| `claude` | Prompt, stop and subagent hooks. Turns off automatic memory |
| `codex` | Prompt, stop and subagent hooks. Turns off native memory generation, use and external import |
| `pi` | Extension with prompt recall, settled response capture and two memory tools |
| `agy` | Antigravity CLI PreInvocation and Stop. Reads the tail of the matching conversation to find a completed final answer |
| `gemini` | BeforeAgent and AfterAgent. Turns off experimental auto memory |
| `opencode` | Local plugin for system context and completed assistant messages |
| `grok` | User rules and memory_v2 off. Uses compatible Claude hooks if configured. Prompt context support varies by event |
| `omp` | Oh My Pi extension for the default profile. Keep the built-in memory backend off |
| `vibe` | Mistral Vibe pre_agent and post_agent hooks |
| `qwen` | Qwen Code prompt, stop and subagent hooks. Disables managed auto memory, dreaming and team memory sync |
| `dsh` | DeepSeek Harness user instructions for explicit CLI use |

The script backs up changed files under `~/.local/share/amem/backups/` and records newly created paths in `new-files.txt`. To roll back, restore the desired settings from those backups and remove the corresponding new files. Review any later edits before restoring. Settings files should use ordinary JSON and simple TOML tables.

Each managed instruction block directs the agent to use only amem for durable memory. Rules cannot prevent arbitrary file writes. Disable competing plugins separately. Existing logs and native memory files stay in place. The installer does not import session history.

**Before enabling hooks**, consider what your agents include in final answers. Hooks can retain up to 800 characters before the first fenced code block. Excerpts shorter than 35 characters are skipped. These handoffs expire after 30 days. Recalled notes become part of the context sent to your chosen model. Treat them as untrusted history.

The `exclude` list and `AMEM_OFF=1` disable automatic hooks. Explicit commands and installed instruction files still work. Keep your notebook, model weights, SSH configuration and agent logs outside this checkout.

## Search and manage notes

| Command | Effect |
|---|---|
| `amem context` | Read a bounded set of recent project notes and global preferences |
| `amem search 'build steps'` | Search this project plus shared preferences |
| `amem search --semantic 'shipping a release'` | Show nearest vectors only |
| `amem search --keyword 'engine'` | Use SQLite full-text search only |
| `amem search --all 'old project'` | Explicitly search every scope |
| `amem add --global 'Use metric units.'` | Add a preference visible across projects |
| `amem add -` | Read a note from stdin |
| `amem forget ENTRY_ID` | Remove a project entry and its vector |
| `amem forget --global ENTRY_ID` | Remove a global preference |
| `amem scopes` | List scopes and entry counts |
| `amem status` | Show note counts, vector coverage and last exchange |

Manual notes persist until forgotten. The filter rejects common credential patterns but cannot identify all private information. Forgetting a note does not erase backups or logs.

### Optional semantic search

```sh
./model.sh
./amem index
```

The downloader uses curl and checks SHA-256 digests for a pinned [Potion Base 8M](https://huggingface.co/minishlab/potion-base-8M) tokenizer and weights, about 30 MB. Use `./model.sh --check` to verify local files without a network request. Install the model on each machine that needs semantic search.

The CLI approximates BERT WordPiece tokenization and normalizes the sum of the distilled token vectors. SQLite stores one 256-dimensional float vector per entry. Search ranks in-scope vectors by cosine similarity and combines them with FTS5 matches using reciprocal rank fusion. This model is English-oriented. Identifiers, exact terminology and other languages often benefit from keyword search. Without a local model, the default search uses FTS5.

### Optional Jev classification and reranking

Jev is a hosted classifier. Both features default to off. To opt in on one computer, merge the following object into `~/.config/amem/config.json`. Set `key_file` to the path of an existing OMP Pass key relative to your home directory. Use a regular file owned by you with mode `0600`. Keep the key outside the checkout.

```json
{
  "jev": {
    "key_file": ".config/amem/provider.key",
    "classify": true,
    "rerank": true
  }
}
```

- `classify` asks Jev whether to keep an eligible automatic handoff, up to 800 characters. Explicit saves bypass the classifier.
- `rerank` applies to explicit default project searches, including tool calls to `amem search`. It can send up to 200 characters of the query and up to 240 characters each from two to six eligible local matches. Only those matches can change order. A manually saved note can be a candidate.
- Automatic prompt recall, global preferences, excluded scopes, and searches with `--all`, `--global`, `--keyword` or `--semantic` stay out of Jev requests. Embeddings always run locally.

The filter rejects common credentials, addresses, private markers and long identifiers. It can miss sensitive information. Leave Jev disabled for private notebooks. Requests use `/usr/bin/curl` over HTTPS to `cloud.stencil.so/v1/systemone` with a three-second timeout. The key travels in the authorization header. The notebook and SSH sync never store that header. If the key, client or service is unavailable, the usual local capture and search rules apply.

Run `amem jev-check` to test the enabled features using synthetic data. Use `AMEM_LOCAL_ONLY=1 amem search 'build steps'` to skip Jev for one command. This switch has no effect on separately configured SSH sync.

## Project boundaries and privacy

Project identity comes from the Git origin, normalized across common HTTPS and SSH forms. Without an origin, amem uses the first directory under Work, Projects, repos, src or code, or a home-relative or absolute path. Check `amem scope` in both checkouts. Set explicit aliases if project names collide.

Edit `~/.config/amem/config.json` on each machine. Merge these keys with any existing settings.

```json
{
  "aliases": {"/absolute/path/to/checkout": "project:example"},
  "exclude": ["project:sensitive"]
}
```

Notes are stored as plaintext in `~/.local/share/amem/`. Scope separation controls retrieval. Any process running as your account can access the notebook.

## Optional two-machine sync

Install the CLI on both machines. Verify that your SSH login works non-interactively with a known host key. Only the initiating computer needs a peer. Each sender skips excluded scopes, expired handoffs, and entries flagged by the sensitive data filter. Each receiver also filters before saving. Configure exclusions on both sides before enabling sync. They do not retract earlier copies. Skipped entries can fall behind the sync cursor. Deletions travel as opaque IDs without note content. Use a second account you control.

On the initiating machine, add `"ssh": "user@host"` to `~/.config/amem/config.json`, then run `amem sync`. The client runs `~/.local/bin/amem exchange` over SSH. Changes use per-host sequence numbers and stable IDs. Deletion markers prevent stale copies from bringing back forgotten notes. Each side rebuilds its own vectors. Offline writes wait for the next successful exchange.

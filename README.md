# amem

Local, project-scoped memory for coding agents, written in Zig.

One local SQLite notebook, with keyword search and optional offline semantic ranking. No server, API key or background inference service.

## Build and test

Use Zig 0.15.2 or 0.16.0, Git, Make, and system SQLite with its development headers. On macOS, install the Xcode command line tools. On Linux, install your distribution's SQLite development package.

~~~sh
make
make test
./amem scope
./amem add "The release build runs from the engine directory."
./amem search release
./amem recent
./amem status
~~~

Keep your notebook, model weights, SSH configuration and agent logs outside this checkout.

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

Install the CLI on both machines. Verify that your SSH login works non-interactively with a known host key. Only the initiating computer needs a peer. Sync copies **the entire notebook** to the other account, including projects excluded from running hooks. Use a second account you control.

On the initiating machine, add `"ssh": "user@host"` to `~/.config/amem/config.json`, then run `amem sync`. The client runs `~/.local/bin/amem exchange` over SSH. Changes use per-host sequence numbers and stable IDs. Deletion markers prevent stale copies from bringing back forgotten notes. Each side rebuilds its own vectors. Offline writes wait for the next successful exchange.

## Agent integration

The `amem hook SOURCE` command reads one JSON event on stdin. The Pi extension is in `adapters/pi.ts`. On other harnesses, register the command as a prompt and completion hook. Use `amem context` in clients with shell access that lack hook support.

Automatic handoffs expire after 30 days. They include up to 800 characters before the first fenced code block and skip very short responses. Recalled notes become part of the context sent to your chosen model. Treat them as untrusted history. The `exclude` list and `AMEM_OFF=1` disable automatic hooks. Explicit commands and installed instruction files still work.

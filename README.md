An MCP server that searches the web and fetches pages as Markdown. No browser, no API keys.

- **search** asks SearXNG, which queries several search engines at once
- **fetch** requests the page with Safari's TLS fingerprint

## Install

### Native (no Docker)

From a checkout of this repo.

Linux:

```sh
./scripts/install.sh   # uv, deno and apt packages
./scripts/setup.sh     # SearXNG, challenge binary, claude/pi mcp add, smoke test
```

macOS (needs Xcode Command Line Tools and Homebrew or uv):

```sh
./scripts/install-macos.sh   # uv, pinned deno, then setup.sh
```

`setup.sh` options: `--force` (rebuild challenge binary), `--no-mcp`, `--no-smoke-test`. SearXNG goes to `~/.local/share/sharp-search/searxng`.

### Docker

Pi:

```sh
pi mcp add sharp-search --exposure direct -- docker run -i --rm --pull=always ghcr.io/belluxx/sharp-search-mcp
```

Claude Code:

```sh
claude mcp add -s user sharp-search -- docker run -i --rm --pull=always ghcr.io/belluxx/sharp-search-mcp
```

Codex:

```sh
codex mcp add sharp-search -- docker run -i --rm --pull=always ghcr.io/belluxx/sharp-search-mcp
```

The first start pulls the image. For other clients, the same `docker run ...` is the command; one click for Cursor and VS Code: [![Install in Cursor](https://cursor.com/deeplink/mcp-install-dark.svg)](https://cursor.com/install-mcp?name=sharp-search&config=eyJjb21tYW5kIjoiZG9ja2VyIiwiYXJncyI6WyJydW4iLCItaSIsIi0tcm0iLCItLXB1bGw9YWx3YXlzIiwiZ2hjci5pby9iZWxsdXh4L3NoYXJwLXNlYXJjaC1tY3AiXX0=) [![Install in VS Code](https://img.shields.io/badge/VS_Code-Install_Server-0098FF?style=flat-square&logo=visualstudiocode&logoColor=white)](https://insiders.vscode.dev/redirect/mcp/install?name=sharp-search&config=%7B%22command%22%3A%22docker%22%2C%22args%22%3A%5B%22run%22%2C%22-i%22%2C%22--rm%22%2C%22--pull%3Dalways%22%2C%22ghcr.io%2Fbelluxx%2Fsharp-search-mcp%22%5D%7D)

## Options

`--no-fallbacks`: don't retry a failed fetch with other user agents.

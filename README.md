[![Neovim](https://img.shields.io/badge/Neovim-0.10+-blue.svg)](https://neovim.io/)
[![Version](https://img.shields.io/github/v/tag/emrearmagan/lens.nvim.svg)](https://github.com/emrearmagan/lens.nvim/tags)
[![CI](https://github.com/emrearmagan/lens.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/emrearmagan/lens.nvim/actions/workflows/ci.yml)
[![License](https://img.shields.io/github/license/emrearmagan/lens.nvim?style=flat-square&color=blue)](LICENSE)

# lens.nvim

Search, read and follow logs from Elasticsearch, OpenSearch, Kibana, VictoriaLogs, Loki, Docker, files and commands without leaving your editor.

<p>
  <img alt="Elasticsearch" src="https://img.shields.io/badge/Elasticsearch-005571?style=flat-square&logo=elasticsearch&logoColor=white">
  <img alt="OpenSearch" src="https://img.shields.io/badge/OpenSearch-005EB8?style=flat-square&logo=opensearch&logoColor=white">
  <img alt="Kibana" src="https://img.shields.io/badge/Kibana-E8478B?style=flat-square&logo=kibana&logoColor=white">
  <img alt="VictoriaLogs" src="https://img.shields.io/badge/VictoriaLogs-621773?style=flat-square">
  <img alt="Loki" src="https://img.shields.io/badge/Loki-F46800?style=flat-square&logo=grafana&logoColor=white">
  <img alt="Docker" src="https://img.shields.io/badge/Docker-2496ED?style=flat-square&logo=docker&logoColor=white">
</p>

<img alt="demo" src="https://github.com/user-attachments/assets/475ae9cc-62b9-40ed-a6c9-f7102e39ea08" />

<div align="center">
<details>
<summary>Demo</summary>

<img alt="demo-gif" src="https://github.com/user-attachments/assets/719ef3bd-c5fd-49c4-a635-11ede82efd58" />

</details>
</div>

> [!CAUTION]
> **Still in early development, will have breaking changes!**

**Quick links**

- [Configuration](#configuration)
- [Sources](#sources)
- [Views](#views)
- [Transformers](#transformers)
- [Highlights](#highlights)
- [Commands](#commands)
- [Keymaps](#keymaps)

## Installation

<details>
<summary><strong>Using <a href="https://github.com/folke/lazy.nvim">lazy.nvim</a></strong></summary>

```lua
{
  "emrearmagan/lens.nvim",
  dependencies = {
    "folke/snacks.nvim",
  },
  -- See Configuration below
  ---@type LensConfig
  opts = {},
}
```

</details>

<details>
<summary><strong>Using <a href="https://neovim.io/doc/user/pack/#vim.pack">vim.pack</a> (Neovim 0.12+)</strong></summary>

```lua
vim.pack.add({
  "https://github.com/emrearmagan/lens.nvim",
})

-- See Configuration below
require("lens").setup({})
```

</details>

<details>
<summary><strong>Requirements</strong></summary>

- Neovim: `0.10+`
- `curl` for Elasticsearch, OpenSearch, Kibana, VictoriaLogs and Loki
- `docker` for Docker sources
- `tail` for file sources

</details>

> [!TIP]
> Run `:checkhealth lens` after setup.
> With no sources configured, `:Lens` opens a demo file with made-up logs. `:Lens open demo` opens it any time.

## Configuration

```lua
{
  -- See Sources below.
  sources = {
    elasticsearch = { ... },
    opensearch = { ... },
    kibana = { ... },
    victorialogs = { ... },
    loki = { ... },
    docker = { ... },
    file = { ... },
    command = { ... },
  },

  -- Time range for sources and views that set none.
  range = "15m", -- "15m", "2h", "7d", "all" or "now-2h..now-1h"
  page_size = 100, -- logs per page

  -- first match wins
  correlation_fields = {
    "trace.id", "trace_id", "traceId", "transaction.id",
    "request.id", "request_id", "requestId", "correlation_id", "correlationId",
  },
  ui = {
    time_format = "%Y-%m-%d %H:%M:%S.%L", -- strftime, %L is milliseconds
    highlights = {}, -- see Highlights below
    fields = { open = false, width = 0.2 },
    inspector = { open = false, width = 0.4 },
    histogram = true, -- the bars of log counts above the logs
  },

  -- See Keymaps below.
  keymaps = {},
}
```

## Sources

A source is one place to read logs from: a cluster, a container, a file or a command.

```lua
sources = {
  elasticsearch = {
    prod = {
      url = "https://es.example.com:9200",
      index = "logs-*", -- default "*"
      time_field = "@timestamp", -- default "@timestamp"
      auth = { type = "api_key", token = vim.env.ES_API_KEY }, -- see Authentication below
    },
  },
  -- Same options as elasticsearch.
  opensearch = {
    dev = {
      url = "https://localhost:9200",
      auth = { type = "basic", username = "admin", password = "admin" },
      insecure = true, -- skip TLS checks, for self-signed certificates
    },
  },
  -- Same options as elasticsearch, the search goes through Kibana.
  kibana = {
    work = {
      url = "https://kibana.example.com",
      space = "ops", -- optional Kibana space
      index = "logs-*",
      auth = { type = "api_key", token = vim.env.KIBANA_API_KEY },
    },
  },
  victorialogs = {
    home = {
      url = "http://localhost:9428",
      account_id = "0", -- optional tenant, sent as AccountID
      project_id = "0", -- optional tenant, sent as ProjectID
    },
  },
  -- Stream labels become fields.
  loki = {
    prod = {
      url = "http://localhost:3100",
      org_id = "tenant-1", -- optional tenant, sent as X-Scope-OrgID
    },
    -- Loki behind Grafana, through its data source proxy.
    -- The UID is at the end of the data source's URL in Grafana.
    grafana = {
      url = "https://grafana.example.com/api/datasources/proxy/uid/<uid>",
      auth = { type = "bearer", token = vim.env.GRAFANA_TOKEN }, -- a service account token with the Viewer role
    },
  },
  -- Each log gets a `stream` field, "stdout" or "stderr".
  docker = {
    api = {
      container = "api", -- name or id
      max_lines = 5000, -- newest lines to read
    },
    nginx = { container = "web", path = "/var/log/nginx/error.log" }, -- a file inside the container
  },
  file = {
    app = {
      path = "~/app/logs/app.log",
      max_lines = 5000, -- newest lines to read
    },
    all = { path = { "/var/log/nginx/*.log", "~/app/*.log" } }, -- several files and globs
  },
  -- Anything that prints logs. A command is a list of the program and its arguments.
  command = {
    journal = {
      cmd = { "journalctl", "-u", "nginx", "-n", "2000", "-o", "json" },
      follow = { "journalctl", "-u", "nginx", "-f", "-n", "0", "-o", "json" }, -- optional, streams new lines for `F`
      max_lines = 5000, -- newest lines to read
      cwd = "~/app", -- optional
      env = { TZ = "UTC" }, -- optional
    },
    k8s = {
      cmd = { "sh", "-c", "kubectl logs deploy/api --tail 2000 | grep -v health" }, -- a shell for pipes
    },
  },
}
```

Every source also takes:

```lua
range = "1h", -- default the `range` option
timeout = 60, -- seconds per request, for sources with a url
views = {}, -- see Views below
transform = {}, -- see Transformers below
```

<details>
<summary><strong>Authentication</strong></summary>

```lua
prod = {
  url = "https://es.example.com:9200",
  auth = { type = "api_key", token = vim.env.ES_API_KEY }, -- a token is a string, or a function that returns one
  -- auth = { type = "bearer", token = vim.env.API_TOKEN },
  -- auth = { type = "cookie", token = "sid=..." }, -- a browser session cookie
  -- auth = { type = "basic", username = "elastic", password = vim.env.ES_PASSWORD },
  -- auth = { type = "oauth", client_id = "lens" }, -- see below
  headers = { ["X-Tenant"] = "team-a" }, -- extra headers, values can be functions too
  insecure = false, -- true skips TLS checks
},
```

> [!CAUTION]
> OAuth is new and not tested with every server yet. It works for my setup, but if it doesn't work for yours, please [open an issue](https://github.com/emrearmagan/lens.nvim/issues).

`auth = { type = "oauth" }` signs in once in the browser with `:Lens auth <source>`. The token is kept and refreshed.
The source has to accept bearer tokens from that issuer.

```lua
prod = {
  url = "https://kibana.example.com",
  auth = {
    type = "oauth",
    issuer = "https://auth.example.com", -- your OAuth or OpenID Connect server, optional when the source names it
    client_id = "lens", -- a public client there
    flow = "browser", -- or "device" to sign in with a code
    redirect_uri = "http://127.0.0.1:8080/callback", -- optional, a fixed one instead of a random port
    scopes = { "openid", "offline_access" }, -- optional
  },
},
```

</details>

<details>
<summary><strong>MCP</strong></summary>

> [!CAUTION]
> MCP is new and not tested with every server yet. If it doesn't work with yours, please [open an issue](https://github.com/emrearmagan/lens.nvim/issues).

Some sources can go through an MCP server instead of their own API. Set `transport = { type = "mcp" }` and point `url` at the server.

```lua
elasticsearch = {
  logs = {
    url = "https://mcp.example.com/mcp",
    transport = { type = "mcp" },
    index = "logs-*",
    auth = { type = "oauth", client_id = "lens" }, -- the server names its auth server, see Authentication
  },
},
```

| Source        | The server needs                                                                                                                                                                                                                                                      |
| ------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| elasticsearch | a `search` tool that takes `index` and the query DSL as an object, and returns the raw search response. The index picker lists the indices and data streams with logs in the time range, or in the default `range` for `all`, and fields come from the logs on screen |
| opensearch    | the `GenericOpenSearchApiTool` of the [OpenSearch MCP server](https://github.com/opensearch-project/opensearch-mcp-server-py)                                                                                                                                         |
| victorialogs  | the `query`, `field_names` and `hits` tools, like the [VictoriaLogs MCP server](https://github.com/VictoriaMetrics/mcp-victorialogs)                                                                                                                                  |
| loki          | the `query_loki_logs` and `list_loki_label_names` tools of [mcp-grafana](https://github.com/grafana/mcp-grafana). Set `transport.datasource` to the Loki data source's UID if Grafana has more than one                                                               |

</details>

<details>
<summary><strong>Custom sources</strong></summary>

A provider is the code behind a source type. Register your own to read logs from any other backend.

```lua
require("lens").register_provider("clickhouse", {
  -- Required. Query languages, the first is the default.
  languages = { { name = "sql", label = "SQL", separator = "=", keywords = { "AND", "OR", "NOT" } } },

  -- Required. Search with req.query, req.range, req.filters, req.sort, req.size and req.cursor.
  search = function(source, req, on_done)
    on_done(nil, {
      records = { { time = 1767000000000, fields = { level = "error", message = "boom" } } },
      next = 100, -- cursor of the next page, nil on the last one
    })
  end,

  -- Optional. Field names your backend knows, for query completion.
  fields = function(source, req, on_done)
    on_done(nil, { { name = "level" }, { name = "message" } })
  end,

  -- Optional. Indices, containers or files to pick from with `gi`, the pick arrives as req.target.
  targets = function(source, req, on_done)
    on_done(nil, { { name = "logs-app", description = "index" } })
  end,

  -- Optional. Streams new logs for `F`. Without it, `F` searches again every 2s.
  follow = function(source, req, on_records, on_exit)
    -- on_records(records) for new logs that match req, on_exit(code, err) when it ends
    return function() end -- stops it
  end,

  -- Optional. How many logs match req, per `step` ms, for the bars above the logs.
  histogram = function(source, req, step, on_done)
    on_done(nil, { { time = 1767000000000, count = 42 } }) -- time is where the bucket starts
  end,
})

require("lens").setup({
  sources = {
    clickhouse = {
      prod = { url = "http://localhost:8123" },
    },
  },
})
```

</details>

## Views

A view is a saved search on a source: its query, filters, columns and time range.

```lua
elasticsearch = {
  work = {
    url = "https://es.example.com:9200",
    views = {
      {
        name = "Checkout",
        key = "1", -- optional, jumps to the view
        query = "service.name: (checkout or payments)", -- in the source's language
        language = "kql", -- optional, one of the source's languages
        range = "1h", -- default the source's range
        sort = "desc", -- "desc" or "asc"
        -- "time" is the log's time, "document" all its fields, fields from a transform work too.
        -- Without it: time, level and message, or all fields when there's no message.
        columns = { "time", "log.level", "service.name", "message" },
        widths = { ["service.name"] = 14 }, -- max widths, the rest fit their values
        filters = {
          { field = "service.environment", value = "production" },
          { field = "http.response.status_code", value = 200, negate = true }, -- NOT
          { field = "error.message" }, -- no value: the field exists
        },
        target = "logs-checkout", -- optional, only this index, container or file of the source
      },
    },
  },
},
```

<details>
<summary><strong>Queries</strong></summary>

Queries use the source's own language. For Lucene on Elasticsearch, OpenSearch or Kibana, set `language = "lucene"`.

```text
# KQL: Elasticsearch, OpenSearch and Kibana
service.name: checkout and not log.level: (debug or info)

# KQL, matched locally: Docker, files and commands
"connection reset" or (level: error and status >= 500 and path: /api*)

# Lucene: Elasticsearch, OpenSearch and Kibana
status:[500 TO 599] AND url.path:/api*

# LogsQL: VictoriaLogs
error _stream:{app="api"} | fields _time, _msg

# LogQL: Loki. Filters on fields from the line need | json or | logfmt
{app="api"} |= "timeout" | json
```

</details>

## Transformers

Transformers reshape logs before you see them. Fields they add can be used in `columns`, but only Docker, files and commands can search them.

Plain lines from Docker, files, commands and Loki are already split into fields:

- JSON, even after a prefix like a timestamp
- logfmt, like `level=info msg="hello"`
- text: a leading timestamp becomes `time`, a word like `ERROR` or `[warn]` becomes `level`, and `key=value` pairs become fields

The time comes from a field like `@timestamp`, `time` or `ts`. Lines in any other format end up in `message`.

To pull more fields out of `message`, add `transform` to the source. Its steps run in order:

```lua
-- Your own step: gets one log and its options, returns the log or nil to drop it.
require("lens").register_transformer("rename", function(rec, opts)
  rec.fields[opts.to], rec.fields[opts.from] = rec.fields[opts.from], nil
  return rec
end)

transform = {
  { "extract" }, -- parse the message field (message, msg, _msg, log or line), or pick one with field = "data"
  { "time", field = "created" }, -- take the time from this field
  { "rename", from = "msg", to = "message" }, -- the step registered above
  function(rec) -- the same inline
    if rec.fields.level == "debug" then
      return nil
    end

    rec.fields.host = rec.fields.host or "local"
    rec.fields.method, rec.fields.path = (rec.fields.message or ""):match("^(%u+) (%S+)")
    return rec
  end,
},
```

## Highlights

Level words, 4xx and 5xx status codes and times are colored already. With KQL, the words you search for are highlighted too. Add your own patterns, like paths or ids:

```lua
ui = {
  highlights = {
    { pattern = "status=%d+", color = "#50fa7b" },
    { pattern = "/api/[%w_/%-%.]+", color = "#8be9fd" },
    { pattern = "%f[%w]user_id=%S+", group = "Identifier" },
  },
}
```

- `pattern` is a Lua pattern.
- `group` is a highlight group, or use `color` with a hex color.

Rules apply to every column except `time`.

See [all highlight groups](https://github.com/emrearmagan/lens.nvim/blob/main/lua/lens/ui/highlights.lua).

## Commands

- `:Lens` opens the source you used last, or the first one by name
- `:Lens open <source>` opens a source on its first view
- `:Lens auth <source>` signs in to an OAuth source in the browser
- `:Lens clear` deletes the query history, the last used source, sign-ins and the log
- `:Lens logs` opens the log in a new tab
- `:Lens close` closes Lens

On Neovim 0.13+, every request goes to `lens.log`, with the response when it fails.

## Keymaps

Set an action to `false` to disable it, or set it to a list to add aliases.

```lua
keymaps = {
  ui = {
    help = "g?", -- keys of the window you're in
    close = "q",
    select = { "<CR>", "o" }, -- open the log, zoom into the bars, show a field's values
    next_view = "<Tab>", -- next view, or Fields and JSON in the inspector
    previous_view = "<S-Tab>",
    next_page = "]p",
    previous_page = "[p",
    first_page = "[P",
    refresh_view = "R",
    search = "i", -- edit the query
    copy = "y", -- the field or value under the cursor
    copy_record = "Y", -- the whole log
  },
  logs = {
    include = "+", -- filter for the value, in the fields panel and inspector
    exclude = "!", -- filter it out
    filters = "X", -- remove filters
    toggle_fields = "f", -- the fields panel
    toggle_column = "<Space>", -- show or hide a field as a column
    time_range = "t",
    source = "s",
    target = "gi", -- index, container or file
    sort = "S", -- newest or oldest first
    follow = "F", -- new logs as they come. Docker, files and commands stream them, the rest search every 2s
    trace = "T", -- logs with the same trace or request id
    surrounding = "C", -- logs just before and after this one, from the same stream in VictoriaLogs and Loki
    history = "gh", -- recent searches
  },
}
```

## TODO

- [ ] MCP server
- [ ] ES|QL for Elasticsearch.
- [ ] More providers: Datadog, CloudWatch, Grafana data sources besides Loki, Kubernetes without a `command`.
- [ ] Sort by any field the source can sort on, picked from a list.
- [ ] Alerts: notify when a followed search matches.
- [ ] Share a search as a link.
- [ ] Search a whole file or Docker log, not just the newest `max_lines`.

## Contributing

Contributions are welcome! If you'd like to contribute, please open an [issue](https://github.com/emrearmagan/lens.nvim/issues) or [pull request](https://github.com/emrearmagan/lens.nvim/pulls) on GitHub. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT License - see [LICENSE](LICENSE) for details.

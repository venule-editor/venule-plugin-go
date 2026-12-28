# venule-go

Go for [Venule](https://github.com/venule-editor/venule).

```sh
ven plugin add venule-editor/venule-plugin-go
```

It brings colours for Go, `go.mod` and `go.work`, gopls for completion, problems, imports, formatting and jumping around, and these commands:

| Keys | What they do |
| --- | --- |
| `Space a k` | check the whole module with `go vet`, or with golangci-lint if the project has a `.golangci.yml`. Also finds problems in files that are not open. `]d` goes to the next one, `Space d` lists them |
| `Space a c` | pick a Go command, add to it and run it, such as `get`, `mod tidy` or `run` |
| `Space a n` | new file with the right `package` line. A folder with `/` at the end makes a new package, and `cmd/shop/` a new program |
| `Space a j` | go from a function to its test and back, or make the test file |
| `Space a h` | look something up with `go doc`. It suggests the name under the cursor |
| `Space a f` | format, through gopls |
| `Space l f` | gopls's quick fixes: organize imports, add an import, fill a struct, add a test and more |

A new Go file that is empty gets its `package` line by itself.

To run tests with `Space a t`, add [venule-plugin-test](https://github.com/venule-editor/venule-plugin-test). For snippets such as `err` and `forr` there is [venule-plugin-snippets](https://github.com/venule-editor/venule-plugin-snippets).

## Language server

```sh
go install golang.org/x/tools/gopls@latest
```

`~/go/bin` has to be on your `PATH`. `Space l g` shows what gopls says if it does not start. All modules of a `go.work` share one server.

It should be gopls 0.22 or newer. The plugin lets gopls look for changed files itself (`fileWatcher`), so that it notices a `go get` or a `git switch`. An older gopls does not know that and says so when it starts.

More of gopls's [settings](https://go.dev/gopls/settings) go into `~/.config/venule/config.toml`:

```toml
[plugins.venule-go.servers.gopls]
settings = { gopls = { gofumpt = true, staticcheck = true } }
```

## Settings

```toml
[plugins.venule-go]
check = "auto"            # what Space a k runs: "vet", "golangci-lint", or "auto" to choose by the project
fill_new_files = true     # the package line in new files
server = "off"            # without gopls
```

`Space a k` needs golangci-lint 2. Shortcuts can be changed too, see [Plugins](https://github.com/venule-editor/venule/blob/main/docs/plugins.md#your-settings).

## Work on it

```sh
ven plugin add ~/code/venule-plugin-go     # links your folder
ven plugin test ~/code/venule-plugin-go    # runs the tests, no Go needed
```

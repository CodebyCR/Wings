# Security

What a page may do, and what Wings refuses.

## What Wings does for you

- Only your app's own pages can call commands: pages from `wings://app`, plus the dev server in debug builds. Other sites
  and iframes can't.
- Only commands you register exist. There is no command to run arbitrary Swift code or programs.
- Links to other websites open in the system's browser, not in your window.
- Every page gets ``ContentSecurityPolicy/default``. It blocks inline scripts, `eval` and scripts from other servers, so
  put scripts in files. Change it with ``WindowOptions/contentSecurityPolicy``.

## Limit a window

A window that shows content you didn't write should get only what it needs:

```swift
app.openWindow("viewer", options: WindowOptions(
    title: "Viewer",
    capabilities: Capabilities(commands: ["loadDocument"], events: [])
))
```

Anything else is rejected with `forbidden_command` or `forbidden_event`. Windows that this window's links open get the same
limits.

## Limit files

Pages have no access to files unless you install ``FileSystemPlugin``. Then they reach the folders you name and what the user
picked in a dialog. `..` and symbolic links that lead out of a folder are refused with `forbidden_path`.

## What is up to you

- Check the arguments of your commands: a bug in the page can send anything.
- Escape text before you put it into `innerHTML`. `Examples/MarkdownViewer` shows this for files from anywhere.
- Leave ``WindowOptions/developerTools`` off in release builds, as it is by default: with it, users can inspect the page and
  call its commands.

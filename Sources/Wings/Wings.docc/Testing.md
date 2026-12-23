# Testing

Test the page in the real web view, and the frontend without the app.

## In the real web view

Page specs are JavaScript files in `Tests/PageSpecs`. Each runs in a fresh copy of your app:

```js
test("greets", async () => {
  document.getElementById("greet").click();
  await eventually(() => document.getElementById("greeting").textContent.startsWith("Hello"));
});
```

```sh
WINGS_SELFTEST=1 swift run NoteTaker     # exit code 0 if everything passed
```

`expect(what, actual, expected)`, `assert(condition, message)`, `rejects(promise)` and `eventually(check)` are built in. `host`
controls what the page can't: `host.answerDialogs({ paths: ["/a.md"] })` answers the next dialog instead of showing it.

`WINGS_PAGE_TESTS=<files or folder>` runs other specs, `WINGS_PAGE_REPORT=<file>` writes the results as JSON.

On a Linux server, run them under `xvfb-run`.

## Without the app

`wings-mocks.js` is a fake `wings` for unit tests in Node or a browser. `wings new` puts it into `Tests/Frontend`:

```js
import { mockInvoke, mockEvents, emitFromHost, clearMocks } from "./wings-mocks.js";

mockInvoke({ greet: ({ name }) => ({ text: `Hello ${name}`, count: 1 }) });
const events = mockEvents();                        // events.emitted records wings.emit
emitFromHost("tick", "12:00");                      // reaches wings.listen
```

# Chrome Local File Access Fix

> **Local HTML pages can't read sibling files? Seeing CORS or `Failed to fetch` in the console?**
> Double-click one `.bat`, choose "fix everything", and Chrome can read local files again.

![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391fe?logo=powershell&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-2563eb?logo=windows&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green)

[中文](README.md) · **English**

---

## First: figure out which kind of blank page you have

This is where most people get stuck — **a blank page when double-clicking an HTML file is not always a browser restriction.**

### Case 1: it's a "project", not a single HTML file — flags won't help

If the HTML contains any of these, browser flags **cannot** fix it; you need a dev server:

```html
<script src="/src/main.js"></script>     <!-- leading slash -->
<script type="module" src="/src/main.js"></script>
import ... from 'three'                   <!-- bare module name -->
```

| Symptom | Why it's blank |
|---|---|
| `src="/src/main.js"` | Under `file://`, `/` means **the drive root**, so the browser looks for `C:\src\main.js` → 404 |
| `import ... from 'three'` | Native browser ESM doesn't resolve bare specifiers; a bundler must do it |
| No `node_modules` | Dependencies aren't installed, so the modules don't exist |

The correct way to run such a project (Vite example — `package.json` should contain `"dev": "vite"`):

```bat
npm install
npm run dev
```

Then open the URL the terminal prints (usually `http://localhost:5173`).

> **Don't burn time on this script for that case — it doesn't do that job.**

### Case 2: genuinely blocked by the `file://` origin policy — this script handles it

A single static HTML file whose page uses `fetch` / `XMLHttpRequest` / `iframe` / `type="module"` to read **sibling files**, with the console showing:

```
Access to ... from origin 'null' has been blocked by CORS policy
Failed to fetch
Not allowed to load local resource
```

**This is Chrome's security design, not a bug**: every `file://` page is treated as an unknown origin and can't read other files on disk. There's no setting for it — only a launch flag or a local server.

---

## Quick start

1. Double-click **`一键修复-双击运行.bat`**
2. Choose **`3`** (fix everything)
3. **Fully quit Chrome** (including the tray icon), then double-click your HTML again

> The flag only applies to **newly started** processes; already-open windows won't pick it up.

---

## Why this script works when many similar tools don't

Adding `--allow-file-access-from-files` looks trivial, but there are **two completely different paths**, and fixing only one isn't enough:

| Path | When it's used | If you skip it |
|---|---|---|
| **A. Desktop shortcut** | You launch Chrome from the desktop icon, then open a file inside it | No flag when launched from the desktop |
| **B. ChromeHTML file association** | You **double-click an HTML file** | **Still blank on double-click** |

**The key point**: double-clicking an HTML file makes Windows run `ChromeHTML\shell\open\command` from the registry — it **never touches the desktop shortcut**.

That's exactly why some tools appear to work: they only fix the shortcut, the status says "fixed", and yet double-clicking is still blank.

B has two levels:

| Level | Location | Rights | Scope |
|---|---|---|---|
| **Per-user** | `HKCU\Software\Classes\ChromeHTML` | No admin needed | Only your account — **recommended** |
| **Machine-wide** | `HKLM\Software\Classes\ChromeHTML` | Needs admin | All users |

Nothing is hardcoded — no drive letters, usernames, or install paths. The script checks the registry `App Paths` keys, three environment-variable directories, then `PATH`, and **stops to let you specify the path manually if it can't find Chrome** (you can drag `chrome.exe` into the window).

---

## Menu options

| Key | Action |
|---|---|
| `1` | Fix the desktop shortcut |
| `2` | Fix the double-click association (current user, no admin) ★ |
| `3` | **Fix everything (1 + 2, recommended)** |
| `4` | Fix the double-click association for all users (needs admin) |
| `5` | Restore all changes |
| `6` | Show current status |

> The menu itself is in Chinese. `1`=shortcut, `2`=user association, `3`=all, `4`=machine association, `5`=restore, `6`=status.

### Command line

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File ChromeFileAccess.ps1 -Action Status
powershell -NoProfile -ExecutionPolicy Bypass -File ChromeFileAccess.ps1 -Action All
powershell -NoProfile -ExecutionPolicy Bypass -File ChromeFileAccess.ps1 -Action Restore
```

If Chrome lives somewhere unusual and isn't auto-detected:

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File ChromeFileAccess.ps1 -Action All -ChromePath "D:\Chrome\Application\chrome.exe"
```

`-Action` accepts: `Menu` (default), `All`, `Shortcut`, `AssocUser`, `AssocMachine`, `Restore`, `Status`.

---

## Test log

All of the following was actually executed, not inferred:

**1. Proving double-click bypasses the shortcut**

```
Actual command after double-clicking an HTML file:
chrome.exe --single-argument xxx.html      ← no flag
```

That's why fixing only the shortcut fails.

**2. After the fix, double-clicking again**

```
chrome.exe --allow-file-access-from-files --single-argument xxx.html   ← flag present
```

**3. End to end** (page fetches a sibling `data.json`, writes the result into the title, title read back)

| State | Window title |
|---|---|
| After fix | `RESULT_OK_world` ✅ |
| Before fix | `Failed to fetch` |

**4. Cleanliness of restore**

After restoring, `HKCU\Software\Classes\ChromeHTML` **doesn't exist at all**; HKCR is back to the original `--single-argument %1`; the shortcut arguments are cleared — no residue.

---

## ⚠️ Three things you must know

### 1. You're removing a piece of the browser's isolation

`file://` pages can now read other files on your disk.
**Don't open untrusted HTML this way** — use an untouched browser entry for everyday browsing.
Run menu `5` to restore whenever you're done.

### 2. It's not a permanent setting

Chrome updates, shortcut rebuilds, or a new machine will wipe it.
When that happens, **run the .bat and pick 3 again** — that's exactly why this script exists.

### 3. Chrome may show an "unsupported command-line flag" warning

Dismiss it — it doesn't affect functionality. Chrome always warns about non-default flags.

---

## A safer alternative

If you'd rather not touch the browser, run a local HTTP server and open the page via `http://127.0.0.1:port`. Everything follows normal website rules and the browser's isolation stays intact:

```bat
:: with Python
python -m http.server 8000

:: with Node.js
npx serve .
```

Then visit `http://127.0.0.1:8000/your-page.html`.

The downside: you can't just double-click the HTML anymore. **Use the flag-based approach day to day, and this one when security matters.**

---

## Project layout

```
Chrome放开本地文件限制/
├── 一键修复-双击运行.bat        ← double-click this
├── ChromeFileAccess.ps1         ← main logic
├── 使用说明.md                  ← detailed Chinese notes
├── README.md                   Chinese README
├── README.en.md                This file
└── 备份/                        ← created at runtime, not in the repo
    ├── 快捷方式/                ← original .lnk files from before the change
    └── 注册表/                  ← .reg exports from before the change
```

> `备份/` is **created automatically the first time the script runs** and holds your pre-change state for restoring.
> Everyone's shortcut paths and registry state differ, so it isn't committed.

---

## License

[MIT License](LICENSE)

Free to use, modify, and distribute.

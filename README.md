<p align="center">
  <img src="assets/Greeting-Card-Maker.png" alt="Greeting Card Maker icon" width="128">
</p>

# Greeting Card Maker

Make folded birthday, Christmas and other cards with your own picture and words, plus a matching envelope, ready to print.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Greeting-Card-Maker)

## ✨ Features

Greeting Card Maker is a PowerShell/WPF tool for making an A5 folded card (printed on both sides of a sheet of A4 and folded in half) and a matching C5 envelope, on your own printer.

- **Occasions to start from**: Birthday, Christmas, Anniversary, Thank you, Get well soon, New baby, Wedding or Blank, each with its own colours, pattern and words.
- **Five pages**: Front, Inside left, Inside right, Back and Envelope, each shown as it will print.
- **Your picture**: add a photo, drag it into place, size it, give it a white frame or let it fill the page. It's kept inside the card file.
- **Words**: click them on the card to change the words, font (handwriting-style fonts first), size, colour, bold, italic and alignment; drag them to move them; add more.
- **Write it for me...**: words written for you, in a warm, funny, loving or short tone, with "Dear ..." and your name added. Without an AI key they come from 64 built-in verses (with matching colours); with your own Claude API key, Claude writes words made for the person from a line about them, and picks colours and a pattern to suit. Nothing changes on the card until you press **Use these**.
- **Colours and patterns**: background shading, and balloons, stars, snowflakes, hearts or confetti across the page or just in a corner.
- **Printing**: Print outside (back and front), Print inside (on the other side of the same sheet; a tick box turns it round for printers that need it) and Print envelope. Microsoft Print to PDF makes a PDF instead.
- **Save picture...** saves the front as a picture for email or messages; **Save** and **Open...** keep cards (`.card` files) to come back to.
- Remembers the window's size and place; light and dark looks, Help and an About box.

## 🖼️ Screenshots

![Greeting Card Maker](docs/screenshots/main-window.png)

Some of the occasions it starts from:

![Card fronts](docs/screenshots/occasions.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- A printer that takes thin card (about 200 gsm) for the best cards; plain paper works too.

## 📦 Installation

1. Download `Greeting-Card-Maker-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Greeting Card Maker.cmd** in the unzipped folder. It makes a **Greeting Card Maker** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Greeting Card Maker.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Greeting Card Maker v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Greeting Card Maker.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Pick the occasion and press **New card**.
2. Click the words on the front to change them, and **Add picture...** to put a photo on it. Use the tabs to do the inside, back and envelope.
3. **Print outside**, put the sheet back in the printer, then **Print inside**. Try once on plain paper to see which way round your printer needs it. Fold it in half.
4. **Print envelope** on a C5 envelope.

## ⚙️ Configuration

**Where settings live:** everything Greeting Card Maker stores is in `%APPDATA%\Greeting Card Maker\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `settings.json`: the window's size and place, Turn the inside round, the look, and for Write it for me the last tone, who cards are from, and your Claude API key if you add one. The key is locked to your Windows account (Windows DPAPI), so the file can't be read for it on another PC or account; it is never put in a card.

**Claude API key (optional):** press **Write it for me...**, then **AI key...** and **Get key**, which opens Anthropic's console. Create a key there (it needs a little credit; a card costs well under a penny) and paste it in. Without a key, Write it for me uses the built-in verses. `AiModel` in `settings.json` chooses the Claude model (empty means `claude-sonnet-5-5`).
- `Greeting Card Maker.log`: what was saved and printed, and anything that went wrong.

Cards are saved in `Documents\Greeting Cards` unless you choose somewhere else.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
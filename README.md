# ClapCat 👏😼🐶

A meme cat or dog pops up at the bottom of your Mac's screen and gives you a sarcastic clap.
Then: freeze frame, dramatic zoom, deal-with-it shades. Bind it to a keyboard shortcut, or run it after your build.

Each run alternates between the black clap cat (with its uncanny human grin) and a standing chihuahua.

- **Real memes, cut out.** The animations are the meme GIFs themselves. macOS's Vision framework removes the background automatically (the same thing as "Lift subject" in Photos) and a white sticker border is added around the animal.
- **Shades on the eyes.** Vision also finds the animal's eyes, so the pixel sunglasses land right on them.
- **Generated sound.** The claps, the empty-hall echo, the boom and the 8-bit sting are all synthesised in code and synced to the clip.
- **Meme caption and subtitles.** An Impact caption with a random developer roast on top (`WORKS ON MY MACHINE`, `0 ERRORS. 847 WARNINGS. SHIP IT.`), streaming-style subtitles at the bottom (`[sarcastic clapping]`).
- **Out of your way.** The window is transparent, clicks go straight through it, and it closes itself after about 6 seconds.

Requires macOS 14 or later. Swift, no dependencies.

On Linux? See [Linux](#linux).

## Build and install

```bash
./fetch-memes.sh                     # downloads the GIFs from Giphy (they are not in the repo)
./build.sh
cp -R build/ClapCat.app ~/Applications/
```

`build.sh` only needs the Xcode Command Line Tools (`xcode-select --install`).

The first build takes a few seconds to cut the GIFs out of their backgrounds. The result is cached in `~/Library/Caches/ClapCat`.

## Run

```bash
./clapcat                         # alternates cat and dog, with a random roast
./clapcat "works on my machine"   # your own caption
./clapcat --cat                   # cat only
./clapcat --dog                   # dog only
./clapcat --loops 6               # clap for longer
./clapcat --mute --no-text --no-shades
```

`./clapcat --help` lists every option.

## Keyboard shortcut (with the Shortcuts app)

1. Open **Shortcuts** and create a new shortcut (⌘N).
2. Add a **Run Shell Script** action containing:
   ```bash
   open -na ClapCat
   ```
   For your own caption: `open -na ClapCat --args "LGTM (didn't read it)"`
3. In the details panel (ⓘ), click **Add Keyboard Shortcut** and press a key combination, for example ⌃⌥⌘C.

If Run Shell Script doesn't run, turn on **Allow Running Scripts** in Shortcuts › Settings › Advanced.
For separate shortcuts for the cat and the dog, use `--args --cat` and `--args --dog`.

## Add your own memes

Drop a GIF, WebP, MP4 or MOV file in:

```
~/Library/Application Support/ClapCat/memes/
```

Start its name with `cat-` or `dog-` (for example `dog-3.gif`) so it joins the cat/dog rotation. Any other prefix counts as a new kind of animal.

The clapping moments are detected automatically. If they're off, put a JSON file with the same name next to it:

```json
{ "from": 1, "to": 12, "clapFrames": [5], "freeze": 2 }
```

- `from`, `to`: which frames to loop (default: the whole clip).
- `clapFrames`: frames where the paws meet; the clap sound plays there.
- `freeze`: the frame it freezes on at the end, where the shades drop.
- `loops`: how many times to play it.

## After a build (or after your coworker's build 😏)

```bash
npm run build && clapcat "wow. it compiled."
```

To use `clapcat` from anywhere:

```bash
ln -s "$PWD/clapcat" /usr/local/bin/clapcat
```

## Linux

`linux/` is a port for X11 desktops (made on Fedora with i3), using GTK 3, cairo and PipeWire. It needs a compositor such as picom for the transparency, plus `node`, `npm` and `ffmpeg`.

```bash
./linux/install.sh      # no root; downloads about 700 MB, then takes ~15 min to cut out the memes, once (needs ~6 GB of free memory)
clapcat --cat
clapcat --pitbull              # Linux only; says "نه بنازم"
clapcat --pitbull "your text"
```

The options are the same as on the Mac, except that the subtitles at the bottom are off unless you add `--subtitles`. Your own memes go in `~/.local/share/clapcat/memes/`. There is no eye detector, so the shades land where the JSON says, in pixels of the original GIF (left eye, then right, on the freeze frame); without it, the position is a guess:

```json
{ "freeze": 2, "eyes": [[270, 105], [325, 95]] }
```

If part of the background gets cut out along with the animal, add `"crop": [left, top, right, bottom]` around the animal, `"erase": [left, top, right, bottom]` over the part to hide, or `"model": "birefnet"` for a better but slower cut-out.

The dog and the cat can play another sound instead of the generated claps, which stay the default:

```bash
clapcat --dog --sound afarin          # a Persian meme with its last word bleeped (or afarin-silence)
clapcat --dog --list-sounds
clapcat --dog --set-sound afarin      # make it the usual one on your machine
```

`install.sh` downloads that sound; it is not in the repo. Your own go in `~/.local/share/clapcat/sounds/dog/` or `cat/`. To line one up with the paws, put a JSON file with the same name next to it, giving the time of its first clap in seconds: `{ "clap": 0.41 }`.

Every kind of animal gets an option: `pitbull-1.webp` adds `--pitbull`. A `"caption"` in a meme's JSON is its text when you don't give one. A GIF, WebP or PNG that already has a transparent background is used as it is, without cutting it out.

Shortcuts for i3:

```
bindsym Mod4+Mod1+c exec --no-startup-id ~/.local/bin/clapcat --cat
bindsym Mod4+Mod1+d exec --no-startup-id ~/.local/bin/clapcat --dog
bindsym Mod4+Mod1+p exec --no-startup-id ~/.local/bin/clapcat --pitbull
```

## Where the GIFs come from

The GIFs belong to their creators on Giphy (exSHOHRUH, MRPERAK, hakimdoski10). That's why they aren't in the repo: `fetch-memes.sh` downloads them straight from Giphy. Only their settings (`memes/*.json`) are in the repo. The exception is the pit bull in `linux/memes/`, which has no download link; it belongs to its creator too.

## License

The code is released under the [MIT License](LICENSE). It does not cover the GIFs, which belong to their creators.

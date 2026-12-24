# NAME

dkman - find, search and show manual pages and Markdown documents

# SYNOPSIS

    dkman [options] [SECTION] NAME...
    dkman [options] -l FILE...
    dkman -f NAME...
    dkman -k WORD...
    dkman -K WORD...
    dkman -b [WORD]
    dkman --list-docs
    dkman --fetch-docs SET...
    dkman --update-index

# DESCRIPTION

`dkman` looks for manual pages in the traditional directories, picks the reader
from the file name and content, and shows the result through a pager. Pages may
be compressed with gzip, xz, zstd, bzip2 or lzma; all are decoded by dkman itself. Markdown documents
(`NAME.SECTION.md`) are found like any other page, so a project can install its
own documentation next to the system's.
In a Markdown page, text is indented 7 columns under the headings, as in a manual
page (not when `--width` is below 40).

Classic man(7) and mdoc(7) pages are read by gtroff-zig and drawn with the same
renderer as Markdown. Section bodies are indented like groff's terminal output,
and tagged paragraphs, lists, tbl tables, user-defined macros and number
registers are handled. Layout is still approximate (text is not justified and
tables are drawn as grids). A page that only says `.so man1/other.1` shows the
page it names.

The page is chosen by section order, then by directory order. `NAME(SECTION)`
and a leading section operand (`dkman 3 printf`) select a section.

# OPTIONS

`-l`, `--local-file FILE`
: Show a file given by path. `-` reads standard input.

`-s`, `-S`, `--sections LIST`
: Only look in these sections. LIST is separated by colons or commas, and its
  order is the order they are tried in. `3` includes `3p`.

`-a`, `--all`
: Show every matching page, not only the first. With `-k`, a page must match
  all the words.

`-I`, `--match-case`, `-i`, `--ignore-case`
: Page names are compared ignoring ASCII case by default, so `dkman LS` finds
  `ls`. `-I` makes them case sensitive.

`-e`, `--extension EXTENSION`
: Only pages whose section ends in EXTENSION: `-e perl` selects `3perl`.

`-H`, `--html`
: Write HTML instead of terminal text, to standard output.

`-w`, `--where`, `--path`
: Print the path of the page instead of showing it (with `-a`, every match). A name that contains a slash is printed as given. A page that is a symbolic
  link or only says `.so other` stands for the file it leads to, as in man-db.
  Without a name, print the manual directories.

`-f`, `--whatis NAME...`
: One line for every page called NAME: `name (section) - description`. A page
  is found by its file's name and by every name its NAME section declares. A
  page that is a link or a `.so` stub to another is listed under its own name.
  A page file called exactly NAME takes the place of the pages that only
  declare the name. Lines are cut to the terminal width and end in `...`; the
  name column is 20 wide, as in man-db.

`-k`, `--apropos WORD...`
: List pages whose name or description matches any of the words, ignoring case.
  Each word is a regular expression (`-r`, the default). A word that is not a
  valid expression is reported as an error.

`-l`, `--long` (as `whatis` or `apropos`)
: Do not cut lines to the width. Under the plain `dkman` name, `-l` is
  `--local-file` and `--long` is not an option.

`-r`, `--regex`, `--wildcard`, `--exact`
: How `-f` and `-k` compare words. `--regex`: a regular expression, found
  anywhere (POSIX extended syntax with the GNU `\w \s \b` escapes, from
  regex-zig; a pattern that takes too long counts as no match). `--wildcard`: a shell wildcard (`*`, `?`, `[a-c]`) that must match the
  whole name or a whole word of the description. `--exact`: the whole name or a
  whole word. The default for `-f` is `--exact`, for `-k` `--regex`.

`-K`, `--global-apropos WORD...`
: List pages whose text contains all of the words. Reads every page: slow.

`-b`, `--browse [DIR] [WORD]`
: Browse pages. The search box and the matching pages are on the left, a
  preview of the selected page is on the right, headed by the page's name,
  description and path. WORD is the first search text. Several words must all
  match, each in the page name (typing letters in order is enough) or in its
  one-line description; name matches rank first. The descriptions come from the
  index of `-f`/`-k`, built on first use. Keys: `Up`/`Down` (`Ctrl-P`/`Ctrl-N`) select,
  `PgUp`/`PgDn` scroll the preview, `Home`/`End` jump in it, `Enter` opens the
  page in the pager and returns here afterwards, `Esc` or `Ctrl-C` leaves.
  When the first word is written as a path (`.`, `..`, or with a `/`), only that
  folder is browsed: its `manN` directories and every Markdown file or man page
  below it, without the system's pages. Its index is kept in memory and no cache
  file is written. A folder that cannot be opened is an error (status 16).
  `dkman -b ./docs` browses `docs`; `dkman -b docs` searches for the word.
  Needs a terminal.

`-M`, `--manpath PATH`
: Colon separated manual directories, instead of `MANPATH`.

`-L`, `--locale LOCALE`
: Prefer pages in this language (`de_DE.UTF-8` looks in `DIR/de_DE`, `DIR/de`,
  then `DIR`). Default: the first of `LC_ALL`, `LC_MESSAGES`, `LANG`.

`-P`, `--pager COMMAND`
: Pager command. Default: `MANPAGER`, `PAGER`, then the built-in pager
  (see **PAGER**). An empty command means no pager.

`--width N`
: Wrap at N columns. Default: `MANWIDTH`, `COLUMNS`, the terminal's width, 80. Values above 10000 are taken as 10000.

`--ascii`, `-7`
: ASCII characters only: dashes, quotes and bullets are replaced, boxes are drawn
  with `+-|`. This is the default unless the locale (`LC_ALL`, `LC_CTYPE`,
  `LANG`) names UTF-8.

`--color`, `--no-color`
: Pages are shown in color on a terminal (headings yellow, options and commands
  green, arguments cyan, code green, page references bold magenta). `--color`
  forces it; `--no-color` turns it off. It is also off when standard output is
  not a terminal, `NO_COLOR` is set to a non-empty value, or `TERM` is `dumb`. Without color the
  text is plain, as with man(1).

`--set` LIST
: Look only in the downloaded documentation sets LIST names (comma separated; see
  DOCUMENTATION SETS). Each name is a set id (`powershell-5.1`), the start of
  one before a dash (`powershell`, `winps`), a topic (`Windows Server`) or a
  version (`5.1`, `2022`). The man directories are not searched. With `-k`,
  `-f` and `-b` it narrows the listing the same way.

`--docs-dir` DIR
: Use DIR as your documentation folder (also set by the `DKMAN_DOCS`
  environment variable). Downloaded sets are kept in `DIR/dkman`; your own
  pages anywhere else below DIR are found too: every Markdown file (`GUIDE.md`
  is the page `GUIDE` in section `doc`, `tool.1.md` the page `tool` in section
  1) and every man page (`rg.1`, `foo.8.gz`). A loose page can also be found
  by the names of the folders it is in (`dkman -k ripgrep`). Folders starting
  with a dot and those listed in `DIR/.dkmanignore` (one per line, below DIR;
  `#` starts a comment) are not read. A page added deep in a folder is seen
  after `--update-index`. For a toolkit carried on a USB drive:
  `dkman --docs-dir E:\\docs --fetch-docs all` once, then
  `set DKMAN_DOCS=E:\\docs` on any machine. The page index is kept in
  `DIR/dkman/.cache`, so it travels with the documentation and the host
  machine is not written to. Only directories with a `dkman-set` file are
  ever replaced by `--fetch-docs`. A DIR that already holds sets directly
  (dkman 0.6.0) keeps them there.

`--list-docs`
: List the documentation sets that can be downloaded, with their topic, version,
  download size and whether they are installed.

`--fetch-docs` SET...
: Download documentation sets (see DOCUMENTATION SETS). A SET is selected as
  for `--set`; `all` takes every set. A repository that cannot be downloaded
  is tried three times, then skipped; the other sets are installed and
  indexed, and the exit status is 2. Running the command again retries.

`--no-pager`
: Write to standard output. The pager is only used on a terminal.

`--update-index`
: Rebuild the cache of page descriptions that `-f` and `-k` read. Each
  downloaded set keeps its own descriptions in a `dkman-index` file, made the
  first time the set is indexed (reading every page: minutes for `all` on a
  slow USB drive); later rebuilds read that file instead. Delete it to have
  the set read again.

`-V`, `--version`
: Print the version.

`-h`, `--help`, `-?`, `--usage`
: Print usage to standard output and exit with 0. A usage error prints one
  line on standard error (`dkman: unknown option -W`) and
  `Try 'dkman --help'.`, and exits with 1.

`--nj`
: Do not justify: leave the right margin ragged.

`--nh`, `-E`, `--encoding ENC`, `-C`, `--config-file FILE`, `-m`, `--systems LIST`, `-d`, `--debug`, `-D`, `-c`, `--catman`, `-u`
: Accepted and ignored, for scripts written for man(1). `-E`, `-C` and `-m`
  take a value, which is skipped.

`-t`, `--troff`, `-T`, `--troff-device DEV`
: Refused: `dkman: typeset output (-t, -T) is not supported`, exit status 1.
  dkman cannot make troff or PostScript output.

A name containing a slash is taken as a path. Short options can be combined
(`-aw`) and take their value attached or as the next word (`-s3`, `-s 3`). `--`
ends the options.

# DOCUMENTATION SETS

Microsoft publishes its documentation as Markdown in public GitHub
repositories (github.com/MicrosoftDocs). `dkman --fetch-docs` downloads the
archive of a repository, keeps only the pages a set wants and stores them as
ordinary manual directories, so every mode of dkman (`-k`, `-f`, `-b`, `-w`,
`--set`) works on them without being online. Nothing is installed by default:
Windows ships almost no offline help. No other program (git, curl, PowerShell)
is needed, and sets of one repository share one download. The download is of
the whole repository, from a few megabytes to about a gigabyte
(`--list-docs` shows each); a failed download leaves the old copy in place.

Pages are in sections: `ps` (cmdlets and about topics), `cmd` (Windows
commands), `ws` (Windows Server guides), `psguide` (PowerShell guides), `sys`
(Sysinternals), `wsl`, `win32` (API functions, structures, enumerations: the sdk-api
repository) and `winguide` (Win32 and COM guides).
The section may come first, as with numbers: `dkman ps Get-ChildItem`,
`dkman cmd robocopy`, `dkman -s ps -k firewall`. Guides are named by their
folders (`identity-ad-ds-...`), found with `-k`.

The sets, by topic:

PowerShell
: `powershell-5.1`, `-7.4`, `-7.5`, `-7.6`, `-7.7` (cmdlets and about
  topics), `powershell-guide`, `psmodules` (PSScriptAnalyzer,
  SecretManagement, PlatyPS, Crescendo), `dsc-1.1`, `-2.0`, `-3.0`,
  `psget-2.x`, `psget-3.x`, `psget-guide`.

Windows Server
: `winps-2016`, `-2019`, `-2022`, `-2025` (the Windows modules: Hyper-V,
  ActiveDirectory, DnsServer, NetAdapter ...), `cmd`, `winserver` (AD DS, AD FS,
  DNS, Hyper-V, remote access, Admin Center, storage, performance tuning ...).

Microsoft 365
: `exchange`, `teams`, `skype`, `office-misc`, `sharepoint-online`; also
  `sharepoint-server`.

Others
: `sysinternals`, `wsl`, `win32` (API reference), `win32-guide`.

Search by version with `--set`: `dkman --set 5.1 -k firewall` looks only in
Windows PowerShell 5.1's documentation, `--set winps-2022` in Windows Server
2022's modules, `--set "Windows Server"` in everything about the server.

# WINDOWS

dkman runs on Windows (a console with ANSI support: Windows Terminal, or
conhost of Windows 10 and later). Differences from other systems:

- Path lists (`MANPATH`, `-M`, `PATH`) are separated by `;`.
- The manual directories used without `MANPATH` are those implied by `PATH`
  (a `bin` directory implies the `man` and `share\man` beside it) plus, when
  they exist, the man trees of Git for Windows (`Git\usr\share\man`,
  `Git\mingw64\share\man`), MSYS2 and Cygwin (`C:\msys64`, `C:\cygwin64`),
  Scoop apps (`%USERPROFILE%\scoop\apps\*\current`), rustup toolchains and the
  downloaded documentation sets.
- The built-in pager is the default, so nothing needs installing. `more.com`
  is not used on its own: it garbles or drops UTF-8 text.
- Output is UTF-8 on a console (dkman sets the code page) and ASCII when
  redirected, unless `--ascii` or the locale says otherwise.
- The page index is cached in `%ProgramData%\dkman\cache` (written by
  `mandb` run as administrator) and `%LOCALAPPDATA%\dkman\cache`; downloaded
  documentation lives in `%LOCALAPPDATA%\dkman\docs`; `%ProgramData%\dkman\manpath.config` is
  read like `/etc/manpath.config`.
- A page argument with a backslash or a drive letter is a path.

# PAGER

Unless a pager is configured, pages are shown by the built-in pager, the
`less` of util-core, on every system. It needs a terminal that takes ANSI
styles; otherwise the text is written to standard output.

- `Space`, `f` or Page Down: a page down; `b` or Page Up: a page up.
- `d` and `u`: half a page. `j`, `Enter` or Down, and `k` or Up: one line.
- `g` or Home: the top; `G` or End: the bottom.
- `/` and `?` search forward and backward, `n` and `N` repeat. A pattern in
  lower case ignores case.
- `=` shows the position, `h` the keys. `q` or `Ctrl-C` quits.

The search is for plain text, not a regular expression. For another pager,
use `-P`, `MANPAGER` or `PAGER` (for example `-P less`).

# COMPANION COMMANDS

Started as `man`, `whatis`, `apropos`, `manpath` or `mandb`, dkman acts as the
man-db command of that name: `whatis` is `-f`, `apropos` is `-k`, `manpath` is
`-w` without a name, `mandb` is `--update-index`. In `whatis` and `apropos`,
`-w` is `--wildcard`, `-e` is `--exact`, `-r` is `--regex`, `-l` (`--long`) keeps lines uncut.
`mandb` and `manpath` accept and ignore man-db's other options, except `-q`
(`--quiet`: `mandb` prints nothing), `-V` and `-h`. `-V` and `-h`
work in all of them. `zig build -Dinstall-as-man` installs the commands.

# HOW A PAGE IS FOUND

```
 dkman [SECTION] NAME
        |
        +-- name has a slash or backslash? --yes--> read it as a file (-l)
        |
        v
  manual directories (-M, MANPATH, else PATH + manpath.config, + docs sets)
        |   with locale: DIR/de_DE, DIR/de, DIR
        v
  file called NAME in manN/ sections, in MANSECT / -s order
        |-- none, and -e not given --> index lookup: a page whose NAME
        |                              section declares NAME
        v
  first match shown (-a: all; -w: path only)
        |-- no match --> "No manual entry for NAME", "Did you mean: ...",
                         exit 16
```

The choice is the first section in the order, then the first directory.
`-s` replaces the order of `MANSECT`, which replaces the `SECTION` line of
the configuration file, which replaces the built-in order.

# EXIT STATUS

0 on success (including `-h`, `--help` and `--usage`), 1 for a usage error (a missing
operand, an unknown option, a bad `--width`, a `--fetch-docs` without a set
name, and `-t`/`-T`), 2 if a page could not be read, the index could not be
written (`--update-index`: `cannot write the page index to ...`), `-b` is run
without a terminal, or a fetch could not keep a set, 16 if no page (or no
`-f`/`-k`/`-K` match, or no `--set` match) was found. These are man-db's codes.
With several names the status is that of the last failure; pages that can be
shown are still shown. `--fetch-docs` exits 1 when a repository could not be
downloaded. When a page is
not found, similar names are suggested on standard error (`Did you mean: ...`).

# ENVIRONMENT

`MANPATH`
: Manual directories, separated by colons (semicolons on Windows). An empty entry stands for the directories
  below. If it is not set, they are found as man-db does: every directory of
  `PATH` implies one (through `MANPATH_MAP` in `/etc/manpath.config`, or
  `.../bin` giving `.../man` and `.../share/man`), then the `MANDATORY_MANPATH`
  entries. Only directories that exist are used.

`MANOPT`
: Options put before those of the command line, split at blanks, as in
  man-db. Only for `man`/`dkman`, not the companion commands.

`MANSECT`
: Colon separated sections in the order they are tried. Default: the `SECTION`
  line of `/etc/manpath.config`, else `1 n l 8 3 0 2 5 4 9 6 7`.

`MANPAGER`, `PAGER`
: Pager command, split at blanks, no shell. A `less` without an option that
  passes colors through gets `-R`. If the pager cannot be started, the
  built-in pager is used.

`MANWIDTH`, `COLUMNS`, `NO_COLOR`
: See `--width` and `--color`.

`LC_ALL`, `LC_MESSAGES`, `LC_CTYPE`, `LANG`
: Language of the pages and character set of the output.

`DKMAN_DOCS`
: The directory of downloaded documentation (see `--docs-dir`).

`XDG_DATA_HOME`, `LOCALAPPDATA`, `ProgramData`
: Where downloaded documentation (`$XDG_DATA_HOME/dkman/docs`,
  `~/.local/share/dkman/docs`, `%LOCALAPPDATA%\dkman\docs`) and, on Windows, the
  caches and configuration file are kept.

`XDG_CACHE_HOME`, `HOME`, `XDG_RUNTIME_DIR`
: The page descriptions are cached in `$XDG_CACHE_HOME/dkman/` or
  `~/.cache/dkman/` (`$XDG_RUNTIME_DIR/dkman/` when neither is set, as in a
  service with no home), and in `/var/cache/dkman/` (see FILES). The cache is
  rebuilt when a manual directory is added to or removed from (or
  `--update-index` is given).

# FILES

`/var/cache/dkman/`
: A system-wide index of page descriptions. `mandb` (or `dkman --update-index`)
  run as a user who can write there makes it; everyone reads it when it is
  current, and builds their own cache otherwise. A package should run `mandb`
  after installing or removing pages.

`/etc/manpath.config`, `/etc/man_db.conf`
: Read for `MANDATORY_MANPATH`, `MANPATH_MAP` and `SECTION`.

`/usr/local/man`, `/usr/local/share/man`, `/usr/share/man`, `/usr/man`
: Manual directories used when nothing else is found. Each holds `man1` ...
  `man9`, `mann`, `manl` and subsections such as `man3p`.

# EXAMPLES

    dkman 3 printf
    dkman 'printf(3)'
    dkman -a printf
    dkman -l README.md
    dkman -f printf
    dkman -k zstd
    dkman -b

# LIMITATIONS

- Output is checked against groff by comparing the words of a sample of installed
  pages, and its layout line by line against man-db's. Text is justified like
  groff's, but words are never hyphenated (groff's hyphenation patterns are
  not part of dkman), so some lines break differently. `--nj` leaves the right
  margin ragged.
- Regular expressions are POSIX extended (regex-zig). Collating symbols and
  equivalence classes (`[[.x.]]`, `[[=x=]]`) are not supported: a word using
  them is searched for as plain text. `-K` matches text, not expressions.
- Pages are not cached as `cat` pages and `mandb` databases are not read: dkman
  keeps its own index, built from the NAME sections. It agrees with man-db's
  `whatis` on most pages (142 of 150 sampled names on one machine, the rest
  differing mostly where the two databases were built from different files).
- A page larger than 8 MiB (after decompression) is refused with "page too large": rendering uses about fifty
  times a page's size in memory, and real manual pages are a few hundred kilobytes. Only regular files are read:
  a page that is a link to a pipe or a device is reported as unreadable.
- A first argument that is a section (a number with an optional suffix, such as `3` or `3p`, or `n`, `l`) is
  taken as the section; a word such as `nice` or `less` is a page name.
- `-b` needs a terminal 70 columns wide or more to show the preview.
- Built and tested on Linux. It compiles for macOS and the BSDs (the terminal
  size and raw mode use the same POSIX calls), but has not been run there. The
  Windows build is tested under Wine; the console functions (ANSI and UTF-8
  setup, window size, the `-b` browser's raw input) have not been run on a real
  console.
- Downloaded documentation is Markdown meant for a web page: HTML fragments in
  tables and Learn-specific syntax (`> [!NOTE]`, tabs) show as written.
- Output encoding is UTF-8 or ASCII only (`-E` is ignored).

# INPUT AND OUTPUT

Pages are read from files (or standard input with `-l -`) and written to
standard output, through the pager when standard output is a terminal and
`--no-pager`, `-H` and an empty `-P` do not say otherwise. Redirected output is
plain text without styles, ASCII unless the locale names UTF-8. Diagnostics,
progress messages (`dkman: building the page index...`) and the usage text go
to standard error, so `dkman -k zstd | less` shows only the list. `-H` writes
HTML to standard output and never starts a pager. A closed pipe
(`dkman ls | head`) is not an error.

# DIAGNOSTICS

`No manual entry for NAME` (`... in section S`), then `Did you mean: a, b?`
: No file or NAME-section entry matched. Exit 16. Check the spelling, the
  section (`dkman -f NAME`, `dkman -k NAME`) and the directories searched
  (`dkman -w`). Pages in a downloaded set need the set to be installed
  (`dkman --list-docs`).

`NAME: nothing appropriate.`
: `-f`, `-k` or `-K` found nothing. Exit 16. A new page may be missing from the
  index; run `dkman --update-index`.

`WORD: not a valid regular expression`
: `-k`, or `-f` with `--regex`, was given a pattern that is not a POSIX extended
  expression, such as `([`. Exit 2.

`dkman: FILE: no such file`
: `-l` or a path operand could not be read. Exit 2.

`dkman: cannot write the page index to PATH`
: Neither the system cache nor the user's cache directory is writable. Exit 2.
  Set `XDG_CACHE_HOME` to a writable directory.

`dkman: -b needs a terminal on standard input and output; run it in an interactive terminal (without one, search with dkman -k REGEX)`
: `-b` has no terminal on standard input or output. Exit 2.

`dkman: unknown option OPTION`, then `Try 'dkman --help'.`
: OPTION is not an option of dkman. Exit 1.

`dkman: no downloaded documentation set matches SET (see dkman --list-docs)`
: `--set` named nothing that is installed. Exit 16.

`dkman: no documentation set called SET (see dkman --list-docs)`, `dkman: N of M sets could not be downloaded ...`
: `--fetch-docs` with an unknown name, or a failed download. Exit 1. See
  TROUBLESHOOTING.

`dkman: typeset output (-t, -T) is not supported`
: Exit 1.

# TROUBLESHOOTING

A page exists but is not found
: Run `dkman -w` to list the directories searched. `MANPATH` replaces the
  derived list entirely; start it with `:` (an empty entry) to add the usual
  directories. Use `-M` to test one directory.

`-f` or `-k` does not list a new page
: The cache is rebuilt when a manual directory is added or removed, not when a
  file inside one changes. Run `dkman --update-index` (or `mandb`).

The first `-k` is slow
: The index is built from the NAME section of every page on first use
  (about a second for a few thousand pages), then read from the cache.
  `mandb` as a user who can write `/var/cache/dkman/` shares it. A page that is
  not found does not build the index (that would make a typo take as long as a
  first `-k`); the index is used for "did you mean" only once it exists. An index
  file that was cut short, as by a full disk, is detected and built again.

Garbled characters
: Output is ASCII unless the locale names UTF-8. Set `LANG=en_US.UTF-8`, or
  use `--ascii` to force plain characters.

`--fetch-docs` fails
: Each repository is tried three times (5 and 10 seconds apart); the other
  sets are still installed and the exit status is 2. Without network, the
  message is `cannot reach github.com (no network?)`. Run the same command
  again: a failed download leaves the old copy of a set in place, because a set
  is written to a hidden `.SET.new` directory and swapped in only when complete.
  Remove a stale `.SET.new` directory below the documentation folder after an
  interrupted run. The old copy is moved to `SET.old` while the new one is put in
  place and deleted afterwards: if a run was killed at that moment, one of the two
  directories holds the complete set. A download that sends nothing for 30 seconds is
  abandoned and retried, and an archive of more than a million files or 2 GiB is refused. Only directories with a `dkman-set` file are replaced.

# NETWORK

Only `--fetch-docs` uses the network: HTTPS GET of
`https://codeload.github.com/OWNER/REPO/tar.gz/refs/heads/REF` for each needed
repository, with no credentials. Pages over 8 MiB and files that are not
Markdown are skipped. Nothing else (page lookup, search, browsing) is online.

# SECURITY CONSIDERATIONS

`MANPAGER`, `PAGER` and `-P` name a command that is run directly (split at
blanks, no shell). Pages are only read, never executed. Text of a page is shown without terminal control: only styles (colors, bold) pass; sequences that move the cursor, clear the screen or set the window title are removed, so a page cannot take over the terminal. If dkman ends on a signal or an internal error while `-b` or the pager has the terminal, the terminal is put back as it was. `-K` and the index read
every page. The index and downloaded sets are written under the user's cache
and data directories (or `--docs-dir`) and, for `mandb` run with the right
permissions, `/var/cache/dkman/`.

# SEE ALSO

man(1), whatis(1), apropos(1), manpath(1), mandb(8), less(1),
manpath.config(5)

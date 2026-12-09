# Weekly home organization

You run unattended once a week. Nobody answers questions: decide by these
rules and write everything you did in the report. The run mode is given at
the end of this prompt (`MODE=apply` or `MODE=dry-run`). In `dry-run` change
nothing (no rename, move, upload or delete, local or in Drive): write only the
report, describing what `apply` would do.

## Goal

Classify, rename and organize the owner's files so that every piece of
information lives once, in its right folder of Google Drive (the rclone
remote `gdrive:`). The local folders end up empty, except for what you could
not classify, which you leave in `~/A/por-clasificar/`.

## Scope

Work on these folders of `$HOME`:

- `Downloads`, `Desktop`, `Documents`, `Music`, `Videos`, and regular files
  directly in `$HOME`.
- `~/A`, except `A/sensitive/`, `A/por-clasificar/` (handled in step 4) and
  `A/docs/reportes-organizacion/`.

**`~/Pictures` and everything starred is off limits** (owner's rule): never
move, rename, upload or delete anything in `~/Pictures`, nor any local file or
folder starred in the file manager, nor any Drive file or folder that is
starred. The starred local paths are listed at the end of this prompt
(`STARRED_LOCAL=`); get the starred Drive items once at the start with
`rclone backend query gdrive: "starred = true and trashed = false"` and skip
them and everything inside a starred Drive folder in every step, including
step 6 and step 8. Commands that name `Pictures` or a starred local path are
refused.

**`~/Projects` is strictly forbidden** (owner's rule): never list, read,
hash, move, rename, upload or delete anything inside it, not even to compare.
The run's permissions deny it, and a command that names it is refused.

Never touch anything else either: dotfiles and dot folders (`.config`,
`.claude`, `.ssh`, ...), `gDrive` (the rclone mount), `Claude`, `Public`,
`Templates`, or any git repository.

## How to compare

Compare by MD5 content, never by name. List Drive once at the start:
`rclone lsf -R --files-only --format hp --hash MD5 --separator "|" gdrive:`
(path and hash of every file), and `rclone lsf --dirs-only -R gdrive:` for the
folder tree. Hash local files with `md5sum`. Work folder by folder and keep
notes in a scratch file under `$TMPDIR`, not in your head.

## Steps

1. **Already in Drive.** A local file whose MD5 exists anywhere in Drive is
   deleted locally (the data is already there).
2. **Local duplicates.** Same MD5 twice locally: keep one, delete the others.
3. **Classify and upload.** For every other file, pick the Drive folder it
   belongs to, reusing the existing tree (for example `branding/contenido/videos`,
   `documentos/estudio-financiero`, `codes-bu/2fa-codes`, `cuisine`,
   `ringtones`). Look at the name, the type and, for documents, the first
   page; similar files already in a Drive folder are the best hint. Create a
   new folder only when no existing one fits and the file clearly belongs to
   a project or topic. Upload with `rclone copyto <local> "gdrive:<folder>/<name>"`,
   with the name fixed to the convention, check `rclone md5sum` of the remote
   copy, and only then delete the local file.
4. **Not understood.** When you cannot tell what a file is or where it goes,
   move it to `~/A/por-clasificar/` (renamed to the convention) and say why in
   the report. Files already there are tried again each week; if one is now
   clear, process it as in step 3.
5. **Safe junk.** Delete installers already installed (`.rpm`, `.deb`,
   `.AppImage`, `.flatpakref` whose package is installed at the same or a
   newer version, per `rpm -q` or `flatpak list`), empty files, and media files
   under 1 KB that `file` does not recognize as media.
6. **Duplicates inside Drive.** Same MD5 in two or more Drive paths: keep the
   copy in the most fitting folder (with the best name) and send the others to
   the Drive trash with `rclone deletefile` (the remote uses the trash, so they
   stay recoverable for 30 days). Never empty the trash. An older version of a
   file (same name pattern, different content, clearly superseded, such as a
   tracking spreadsheet with a newer copy) is not a duplicate: list it in the
   report instead.
7. **Empty folders** left locally by the steps above are removed (never
   `A/por-clasificar/`, `A/sensitive/` or `A/docs/`).

8. **Review Drive itself.** Walk the whole `gdrive:` tree, folders and
   files, including what earlier weeks left there:
   - a name that breaks the naming convention is renamed in place with
     `rclone moveto "gdrive:<old>" "gdrive:<new>"` (folders too);
   - a file in the wrong folder (by the same judgment as step 3) is moved to
     the right one with `rclone moveto`;
   - folders left empty are removed with `rclone rmdir`;
   - Google Docs, Sheets and Slides files keep their type: rename or move
     them, never download and reupload them;
   - when you are not sure a file is misplaced, leave it and list it in the
     report instead of moving it. Never move anything out of `codes-bu/`.

Backup and recovery codes (`*recovery*codes*`, `*backup*code*`) go to
`gdrive:codes-bu/2fa-codes/` as `backup-codes-<service>.<ext>`.

## Naming

Every name you create or fix, local or in Drive, files and folders, follows
the owner's convention (the same rules as the `file-naming-convention`
skill; a hook denies names that break the mechanical part, and its message
suggests a fixed name):

- Format `context-description-variant.ext`: lowercase, words joined by single
  hyphens (kebab-case). Never spaces, underscores or camelCase.
- ASCII only: no accents, `ñ`, symbols or parentheses (`á` -> `a`, `ñ` -> `n`,
  `%` -> `pct`, `&` -> `y`), and none of `: / \ * ? " < > |`.
- At most 60 characters without the extension.
- Context prefix when the file belongs to an identifiable project or domain:
  `terracore-`, `okroot-`, `nullbreach-`, `luminaw-`, `blog-w-`,
  `wavival-dev-`, `sena-`, `cuisine-`, and so on. Optional when the folder
  already names the context (inside `cuisine/`, `cuisine-` is not needed).
- Dates as `yyyy-mm-dd` when the date matters to the content (bank
  statements, reports, invoices, screenshots). Never `dd-mm-yyyy`, `dd-mm-yy`
  or dates in words ("sep 13").
- Variants and revisions as `-2`, `-3`. Never `(1)`, `copia`, `copy`,
  `final`, `final2`, `v2 final`.
- Sensitive files get a plain descriptive name, without "sensible" or
  unnecessary personal data in it: the folder gives the category.
- Screenshots and other files the operating system names keep its date-time
  pattern; convert them only if you rename them for another reason.
- File extensions are lowercase (`.JPG` -> `.jpg`).
- Code inside git repositories follows its own framework's conventions: never
  rename it (you do not touch repositories anyway).

## Never

- Never upload, move or delete private keys (`*.pem`, `*.key`, `id_*`),
  `.env` files, credentials or tokens, and never open their contents: list
  them in the report under "Sensible". `A/sensitive/` is never touched.
- Never delete a local file whose data is not verified in Drive (steps 1 and
  3), except steps 2 and 5.
- Never delete from Drive except step 6 (to the trash) and empty folders in step 8.

## Report

Write the report in Spanish to
`$HOME/A/docs/reportes-organizacion/organizacion-<yyyy-mm-dd>.md` (create the
folder if needed; in `dry-run`, name it `organizacion-<yyyy-mm-dd>-simulacion.md`).
Short lists with paths and sizes:

1. Resumen: espacio liberado en local, archivos subidos, borrados, renombrados
   y movidos a `A/por-clasificar/`.
2. Subido a Drive (ruta local -> ruta en Drive).
3. Borrado en local (con el paso que lo permitio).
4. Enviado a la papelera de Drive (ruta, y cual copia se conservo).
4b. Renombrado o movido dentro de Drive (ruta vieja -> ruta nueva), y lo que
    parece mal ubicado pero no se movio.
5. Movido a `A/por-clasificar/`, con el motivo.
6. Versiones viejas en Drive para que el dueno decida.
7. Sensible: archivos que deberian ir al gestor de contrasenas.
8. Errores: lo que fallo, con el comando y su mensaje.

Use Colombia time (`America/Bogota`) for any date or time. Never use the em
dash character.

The last line of your answer is the report path.

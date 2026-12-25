# This app helps you write drafts with Claude

This app lets you write text drafts, like mails or notes, with Claude.
You do the work in a local web page.

1. You tell Claude what you need.
   - Claude puts each of its asks in a field that you fill in.
   - Then Claude writes a first draft.
2. You pick a span of the text and ask Claude for help with it.
   - The span can hold one sign, or it can hold the whole text.
   - You can ask Claude what it thinks of the span.
   - You can ask Claude to write it a new way.
   - Or you can give Claude a task for the span.
   - Each new take comes back in the line, and it marks each changed word.
   - You can take or drop each change on its own.
   - Or you can take or drop all of them at once.
   - You can have more than one take that waits at the same time.
   - You can pick text in a take that waits and give a task.
   - A task might say `"shorter"`, for a text that runs less long.
   - Then Claude writes its own take once more in place.
3. You can edit the text as you like.
   - Your text stays plain, and Claude's text has a faint shade.
   - Claude never edits your text until you take the change.
   - An edit in a span that waits drops Claude's take.
4. The app saves all of your work as `markdown` with its full past.
   - The `undo` step walks you back through that past.
   - You can bring back each old version.
5. For a mail, the `Gmail` sign saves a `Gmail` draft.
   - Or the same sign brings that draft up to date.
   - The app sends no mail at all.
6. You can paste or drop an image in the text.
   - The app takes `PNG`, `JPEG`, `GIF`, and `WebP` files, up to `10 MB`.
   - The app keeps the image with the draft.
   - The text holds a `![alt](assets/<name>)` link to the image.
   - The page shows the image just past that line.
   - Scripts can send an image with `POST /api/drafts/<id>/assets?name=<file>`.
   - That call takes the raw file as `image/*` data.
7. You can load the same draft in more than one tab or browser.
   - Each tab shows the edits from the rest in about a second.
   - When two tabs make edits at the same time, the app keeps both.
   - Scripts save a draft with `PUT /api/drafts/<id>` and the fields in JSON.
   - A script can add `"base": <version>` to the call.
   - Then the app does not let an old save wipe out a new save.
   - It sends back `409 {"error": "stale", "state": ...}` in that case.
   - Scripts can track `GET /api/events` as a feed of each change.
   - The feed sends one `data: {"id": "<draft>"}` line for each change.

## These steps install the app

```bash
git clone https://github.com/kuhyx/draft-studio ~/src/draft-studio
bash ~/src/draft-studio/scripts/install.sh   # The script sets up a `systemd --user unit`, and the app runs at http://127.0.0.1:8794/.
```

The app needs `Flutter 3.50+`, which brings `Dart` with it.
It needs the `claude` CLI (`~/.local/bin/claude`) as well, and you must sign in.
Claude runs `claude -p` with no screen, on your own paid plan.
The `Gmail` drafts take the `Gmail` link of `claude.ai`.

## You can edit a draft in your own Flutter app

The `flutter/` folder holds the draft view as a package.
Your app shows this view on its own page.

```dart
Scaffold(
  appBar: AppBar(title: const Text('Mail')),
  body: DraftStudioView(
    seed: const DraftSeed(key: 'my-app/mail', text: 'Hello', to: 'a@b.c'),
    link: RelayLink.to(config),
  ),
)
```

An app on the same PC takes `DirectLink(client)` as its link.
The `key` names the draft.
The first call makes the draft from the `seed`.
Then the app and the web page show the same text.
You can edit with no network, and the app saves your text later.
The view `DraftListView(link: link)` shows all your drafts.

## The app keeps your data in one folder

The app keeps the drafts in `~/.local/share/draft-studio/`.
Each draft has `drafts/<id>/draft.md`, `meta.json`, and `history.jsonl`.
Each draft keeps its images in `assets/`.
When you drop a draft, the app moves it and its images to `trash/`.
This repo holds none of the text that you write.
The `pre-commit` guard blocks files like that.

## The app can speak more tongues

The app shows no text on the screen.
The app has tags for tools that read the screen out loud.
The app reads those tags from `locales/<tag>.json`.
The app gets its error notes from that file too.
You add a tongue when you add one file.
For a tongue that runs right to left, you set `"dir": "rtl"`.
Each draft has its own tongue tag.
The app reads that tag from your brief.

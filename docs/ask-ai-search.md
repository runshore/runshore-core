# How Ask AI searches, and the optional TEI service

Ask AI answers from a fixed set of reviewed RunShore documents that ships with your installation. It searches them in one or two ways.

## Keyword search (always on)

Ask AI finds documents by the words in your question. This needs nothing extra and is always available. Every answer shows the files and line numbers it used.

## Meaning search with TEI (optional, off by default)

TEI stands for Text Embeddings Inference. It is a small service that turns text into numbers, so that Ask AI can also find passages that mean the same as your question but use different words. For example, a question about "a database that will not start after a power cut" can then find a document about crash recovery.

When TEI is on, Ask AI combines meaning search and keyword search (hybrid). When it is off, Ask AI uses keyword search only.

- TEI runs inside your own cluster, in the `runshore-ai` namespace. It only receives the text of your question. Your question is not sent to any outside service by TEI.
- While it runs, TEI uses up to about 1 GB of memory (its limit is 1024 MiB). Switch it off if the machine is short of memory.
- The first start also downloads the search model (about 130 MB) once. It is kept on a 1 GiB volume, so later starts do not download it again.
- TEI never changes anything on your systems, and neither does Ask AI.

## Turn TEI on or off

Run these on the computer where `kubectl` reaches your RunShore cluster and where the RunShore UI runs (the Mac, the Linux host, or the Windows WSL session), from the RunShore folder:

```bash
bash scripts/maintenance/tei_control.sh status
bash scripts/maintenance/tei_control.sh on
bash scripts/maintenance/tei_control.sh off
```

- `status` shows whether the pod and the connection are running and which search Ask AI is using. It changes nothing.
- `on` starts TEI, waits until it is ready, and opens the connection the RunShore UI uses (`127.0.0.1:18080`).
- `off` closes the connection and stops TEI, which frees its memory.

Running `on` or `off` twice is harmless. If port 18080 is already used by something else, the script says so and stops. You can choose another port with `TEI_LOCAL_PORT`, and then set `RAG_QUERY_EMBED_URL=http://127.0.0.1:<port>` for the RunShore UI.

## What to expect

- After you turn TEI on or off, Ask AI notices within 30 seconds.
- If TEI stops answering while it is on, Ask AI waits at most 3 seconds once, then answers from keyword search for the next 30 seconds before trying TEI again. Answers keep working without it.
- If the search index does not match the documents, or TEI is missing, Ask AI says that it used keyword search.
- If nothing relevant is found, Ask AI should say so, and should not guess.
- The Ask AI tab shows one line saying which search is in use: "keywords + meaning" or "keywords only", with the reason (for example, the embedding service is off). It checks again every 30 seconds and only reads; it never turns anything on or off.

## Turning meaning search on or off from the app

In the app, the button row at the top (next to Disk Space and Restart App) has one button that shows the state: **AI Search: On**
(green dot) or **AI Search: Off** (grey dot). Pressing it does the opposite. It runs the same steps as
`scripts/maintenance/tei_control.sh on` and `off` and shows the output in the Activity tab. It cannot run anything else.
Ask AI never has access to it. The state is read again every 15 seconds and after each press.

The app must be started from a terminal where `kubectl` reaches your cluster. With the Lima setup, set
`TEI_LIMA_INSTANCE=runshore-linux` (your Lima instance name) in that terminal before starting the app, so the buttons can reach it.
The first start can take a few minutes while the model loads; Ask AI keeps using keyword search until then.

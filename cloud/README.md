# Not Boring Cloud

A small server you host yourself. The app uploads a screenshot or a recording to it and gets back a share link. Anybody with the link sees a clean page with the picture or video and a Download button. Nothing is listed or indexed: only people who have the link can find a file.

It is one Cloudflare Worker, one R2 bucket (the files) and one D1 database (a few rows of bookkeeping). There are no accounts: one secret token, which you type into the app, lets it upload.

## What it costs to think about

- **R2 storage** is billed per gigabyte per month, and R2 has **no egress fee**, so the bytes people download through your links are not billed. R2 has a free monthly allowance; see Cloudflare's R2 pricing page.
- Workers and D1 have free allowances that a personal screenshot tool is very unlikely to exceed.
- What opening links does use is requests: links need no token and are not rate limited, every request to a link costs a Worker request, one D1 read and one R2 read operation, and opening one link makes more than one request (the page, then its file; a video may ask for its file in several ranges). So a link that is passed around widely uses up those allowances, bounded only by your plan's request limits.
- Nothing is deleted automatically except uploads that were started and never finished (after 24 hours) and deletions that failed and are retried daily. To delete a file, send the `DELETE` call from the table under "How it works", with your server's address, your token and the id at the end of the link: `curl -X DELETE -H "Authorization: Bearer <token>" <address>/api/v1/uploads/<id>`. It answers 204 for an id it does not know too, so a mistyped id looks like success: open the link afterwards, and it should say "not found". If you remove a file in the R2 dashboard instead, its link answers "not found" too, but its record stays in the database (and the link works again if the file is put back); the `DELETE` call removes it for good.

## Set it up

You need a Cloudflare account and Node.js 22.19 or newer. R2 has to be enabled once in the Cloudflare dashboard (R2 Object Storage in the sidebar) before the bucket can be created; Cloudflare asks for a payment method for that, even though the free allowance covers light use.

```sh
cd cloud
npm install
npx wrangler login
```

1. **Create the bucket and the database.**

   ```sh
   npx wrangler r2 bucket create not-boring-cloud
   npx wrangler d1 create not-boring-cloud
   ```

   The second command prints a `database_id`. Open `wrangler.jsonc` and replace `<your database id>` with it. If you chose another bucket name, change `bucket_name` too.

2. **Create the tables.**

   ```sh
   npx wrangler d1 migrations apply DB --remote
   ```

   Run this again before every later deploy: a new version may add columns.

3. **Deploy.**

   ```sh
   npx wrangler deploy
   ```

   Wrangler prints the address of your server, such as `https://not-boring-cloud.<your-subdomain>.workers.dev`.

   Until the token is set in the next step, the server refuses every upload.

4. **Set the secret token.** Pick a long random string (for example the output of `openssl rand -hex 32`):

   ```sh
   npx wrangler secret put NBS_TOKEN
   ```

   Keep it somewhere safe; you will paste it into the app. This is done after the first deploy, so the Worker already exists.

5. **Optional: your own domain.** In the Cloudflare dashboard open the Worker, then Settings, Domains & Routes, and add a custom domain (the domain must be on Cloudflare). Then set `PUBLIC_BASE_URL` under `vars` in `wrangler.jsonc` to that address, without a trailing slash, and deploy again. The server then uses it in its API answers and in the link previews of its pages. The app builds the links it copies from the address you enter in Settings, so enter the custom domain there too.

6. **In the app**, open Settings, choose the cloud destination, and enter the address of your server and the token.

### Settings you can change

Set these under `vars` in `wrangler.jsonc`:

| Name | Meaning | Default |
| --- | --- | --- |
| `INSTANCE_NAME` | Shown on the home page and in link previews | `Not Boring Cloud` |
| `PUBLIC_BASE_URL` | The address the server uses in its API answers and link previews (the app builds its links from the address entered in Settings, so enter your custom domain there) | the address of the request |
| `MAX_SIZE` | Largest file in bytes, as a string. At most `"83886080000"` (80,000 MiB, what R2's limit of 10,000 parts holds in the server's 8 MiB parts); a larger value counts as that | `"5368709120"` (5 GiB) |

Only PNG, JPEG, HEIC, WebP, GIF, MP4 and QuickTime files are accepted.

### Expiring and protected links

Settings › Cloud in the app can make new links expire and ask for a password. An expired link answers like one that never existed, and the daily clean-up deletes its file. The server keeps a salted hash of the password. It does not limit guesses by itself: add a [rate limiting rule](https://developers.cloudflare.com/waf/rate-limiting-rules/) for `POST` requests if a link matters, and choose a long password.

## Run it on your own computer

Nothing here touches your Cloudflare account; files and the database live in `.wrangler/`.

```sh
cd cloud
npm install
echo 'NBS_TOKEN=pick-a-token' > .dev.vars     # this file is never committed
npx wrangler d1 migrations apply DB --local
npx wrangler dev
```

Then the server answers on `http://localhost:8787`. Try it:

```sh
curl -H "Authorization: Bearer pick-a-token" http://localhost:8787/api/v1/me
```

## Run the tests

```sh
cd cloud
npm install
npm test            # runs inside the Workers runtime with a local bucket and database
npx tsc --noEmit    # type check
```

## How it works

The app talks to `/api/v1` with `Authorization: Bearer <token>`:

| Call | Purpose |
| --- | --- |
| `GET /api/v1/me` | Name of the instance and its limits |
| `POST /api/v1/uploads` | Start an upload: `{"name", "mime_type", "size"}`, optionally `"expires_in"` (seconds) and `"password"`, returns `{"id", "link", "part_size", "expires_at", "protected"}` |
| `PUT /api/v1/uploads/{id}/parts/{n}` | Send part `n` (every part is `part_size` bytes except the last) |
| `GET /api/v1/uploads/{id}` | Which parts have arrived |
| `POST /api/v1/uploads/{id}/complete` | Finish the upload |
| `DELETE /api/v1/uploads/{id}` | Remove it |

Public, no token: `POST /{id}` takes a protected link's password, `GET /{id}` is the page, `GET /{id}/raw` is the file itself (add `?download=1` to download it), `GET /robots.txt` asks search engines to stay away.

A link is ten random letters and digits. It is not guessable, but anyone you give it to can pass it on, so treat it like a private link rather than a password.

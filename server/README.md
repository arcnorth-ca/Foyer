# Foyer Drop (optional server)

A tiny web app you host yourself. Send **notes**, **drawings** and **photos** from any phone.
Foyer shows notes and the newest drawing on the home screen and can use the photos as its screensaver.

## Run it (Docker)

```bash
cd server
docker compose up -d --build
```

Open `http://<your-server-ip>:8080` (or your own domain) and create the first account. That account is the owner.

**Foyer updates:** TVs and PCs update straight from GitHub, so the server isn't needed for that. It still keeps a copy
of each new version (it checks GitHub every 10 minutes, no token needed), for any box set to update from Foyer Drop in
Developer options. A token (TVs → Foyer updates from GitHub, or `GITHUB_TOKEN` in `.env`) is only for a private fork.

**Updating it later:** from the computer with this repo, run `bash tools/deploy-drop.sh`. It copies the new page and
server over and restarts it; accounts, TVs, notes and photos (in `data/`) are left alone.

The page looks like Foyer itself: one of Foyer's photo scenes behind it (the one for the time of day), frosted glass
cards, Plus Jakarta Sans, and white for whatever is selected.

## Link a TV (no long tokens)

1. On the TV: Settings → Home screen → **Foyer Drop** → **Link this TV**. Enter the server address once.
2. The TV shows a 5-character code.
3. On the web page: sign in → **TVs** → type the code. The TV links itself within a few seconds.

Unlink a TV any time from the same page.

## Open on TV

The **Apps** tab on the web page lists the apps on your TV. Tap one and the TV opens it, or paste a link (a YouTube video, for example).
Foyer has to be on screen on the TV; a request that is not picked up within 20 seconds is dropped.

## Remote

The **Remote** tab has arrows, OK, Back, Home, Menu and play buttons, plus a box that types on the TV.
It works fully inside Foyer. In other apps it needs Foyer's Home button service turned on: Back, Home and the
play buttons always work there, while arrows, OK and typing work in many apps but not in ones that draw
their own screens (Netflix, YouTube).

## Forgotten passwords

The owner opens **TVs → Accounts → Reset code** and passes the code on. The person taps "Forgot password?"
on the sign-in page. If the owner is locked out, run this on the server:

```bash
docker compose exec foyer-drop python reset.py <account name>
```

## Several people, one TV (households)

A TV belongs to one account, and that person can let others use it:

1. The TV's owner opens **TVs → People who can use my TVs → Add a person** and gets a code (good for 24 hours).
2. Someone new chooses "Create an account" and enters that code. Someone who already has an account enters it under **TVs → Join someone's household**.
3. They can now send notes, drawings and photos, open apps and use the remote on that TV, signed in as themselves. Notes show their name.

Only the owner can link or unlink TVs and add or remove people. A person in more than one household picks which TVs to send to with the buttons at the top of the page.

## Family and friends

**Anyone with a Foyer TV can join on their own.** On the sign-in page they tap **Create an account** and type the
5-letter code their TV shows (Settings → Home screen → Foyer Drop → Link this TV). The account is made and that TV
links itself in one step. A code is only good while a TV is showing it, so nobody can sign up without a Foyer TV.

- **Forgot password?** They type the code one of their own TVs shows (Link again). A code from someone else's TV is
  refused. You can still make reset codes for anyone on the TVs page.
- **Households that sign up on their own** can't send game files, and get `QUOTA_MB` (250 MB) for photos and drawings.
  On the TVs page, **Trust** lifts both for someone you know. Your own household and people who join with your
  **invite code** have no limits.
- `OPEN_SIGNUP=0` in `.env` turns this off: then only invite codes work.

Each account has its own TVs, notes, drawings and photos.

## Notes

- Everything is stored in `./data` (a SQLite file and the pictures). Back that folder up.
- Photos are shrunk to 1920 px on upload so the stick stays fast.
- Notes disappear after 24 hours by default (`NOTE_HOURS`), or choose how long on the page.
- Away from home: put it behind HTTPS with a **Cloudflare Tunnel** (see below). Do not open the port raw to the internet:
  the sign-up limits trust Cloudflare's `CF-Connecting-IP`, which only Cloudflare should be able to set.

## On the internet with Cloudflare (foyerdrop.arcnorth.ca)

1. In Cloudflare: **Zero Trust → Networks → Tunnels → Create a tunnel** (Cloudflared), name it `foyer-drop`, and copy
   the token it shows.
2. On the server, add the connector next to Foyer Drop (in `docker-compose.yml`):
   ```yaml
     cloudflared:
       image: cloudflare/cloudflared:latest
       restart: unless-stopped
       command: tunnel --no-autoupdate run
       environment:
         TUNNEL_TOKEN: ${TUNNEL_TOKEN}
   ```
   and put `TUNNEL_TOKEN=…` in `.env` (never in the repo). `docker compose up -d`.
3. Back in the tunnel: **Public hostname → Add**: subdomain `foyerdrop`, domain `arcnorth.ca`, service
   `http://foyer-drop:8080`. Cloudflare makes the DNS record and the HTTPS certificate by itself.
4. Close port 8080 to the outside if it was ever open. The tunnel reaches out from your server, so no port forwarding
   is needed.
- Upgrading from the first version (the one with `FOYER_TOKEN`): the token is no longer used. Photos already sent move to the first account you create. Old notes are not kept.

## Search on the TVs

Search on the TV shows which streaming apps have a show, using TMDB's "where to watch" lists
(from JustWatch). It needs a free TMDB key: make an account at themoviedb.org, go to
Settings → API, create a key, and paste it on this server's TVs page (owner only) under
"Search on your TVs". Or set `TMDB_KEY` in `.env`. The TVs never see the key.

# Set up "Sign in with Google"

The people who use the app press **Sign in with Google**, allow access in the
browser, and are done. For that to work, whoever builds the app does this
once: make a Google Cloud project and put its client ID and secret in the
build. It costs nothing and takes about ten minutes.

These steps follow Google's documentation as it read when this guide was
written, but they were not tried from start to finish at that time. Google
renames buttons and moves pages now and then: where a label differs, look for
the one that means the same.

## Before you start

- Use an account that belongs to the company, not to one person: the project
  decides whether sign-in works for everybody.
- The client ID tells Google which app is asking. Google requires one of
  every app that signs people in.
- A secret inside a desktop app can be read by someone who takes the app
  apart, and Google says so itself. It gives nobody access to a Drive: each
  person still signs in and allows it, and the app protects each sign-in
  with PKCE. Keep both values out of the repository all the same.
- A build without these values still works: a person can enter a client ID
  and secret of their own under Settings › Cloud › **Advanced**.

## 1. Create a project

1. Open the Google Cloud console at <https://console.cloud.google.com> and
   sign in. On a first visit, accept the terms.
2. Open the menu (☰) and choose **IAM & Admin › Create a Project**. The
   project picker at the top of the page offers a new project too.
3. Give it a name, such as "Openshot", leave the rest as it is, and press
   **Create**.
4. When it is made, check that the picker at the top shows it: every step
   below happens in this project.

## 2. Enable the Google Drive API

1. Menu › **APIs & Services › Library**.
2. Search for "Google Drive API", open it, and press **Enable**.

## 3. Configure the consent screen as External

The consent screen is the page where Google asks whether the app may use your
account. Its settings are under **Google Auth platform**.

1. Menu › **Google Auth platform › Branding**. If it says that it is not
   configured yet, press **Get Started**.
2. **App information**: "Openshot" as the app name, and a user
   support email. People who sign in can see that address. Next.
3. **Audience**: choose **External**. Next.
4. **Contact information**: an address where Google can reach you. Next.
5. Agree to the Google API Services User Data Policy, then **Continue** and
   **Create**.

## 4. Add the one scope

A scope is one thing the app may do with your account. It needs only
`drive.file`: the app can see and change the files it put in your Drive, and
nothing else there.

1. Google Auth platform › **Data Access › Add or Remove Scopes**.
2. Find `https://www.googleapis.com/auth/drive.file` (typing "drive.file" in
   the filter finds it), tick it, confirm, and press **Save**. Add no other
   scope.

`drive.file` is one of the scopes Google calls non-sensitive, so no review
by Google is expected.

## 5. Set the publishing status to In production

1. Google Auth platform › **Audience**.
2. Under the publishing status, press **Publish app** and confirm. It now
   says "In production".

Leave it at "Testing" and Google ends your sign-in seven days after you allow
it: uploads then stop until you connect again. "Testing" also lets in only
the accounts listed there. "In production" lets anybody sign in. If the
button cannot be pressed, Google wants something more on the Branding
page first: fill in what it marks there and come back.

## 6. Create an OAuth client of type Desktop app

1. Google Auth platform › **Clients › Create Client**.
2. **Application type**: **Desktop app**. Name it as you like, for example
   "Openshot", and press **Create**.
3. Google shows the client ID and the client secret. Copy both now, or
   download the file it offers: once that window is closed, Google does not
   show the secret again. If it is lost, make a new client.

## 7. Put them in the build

1. Open `apps/macos/Config/Local.xcconfig`. Git ignores this file. If there
   is none, copy `Local.xcconfig.example` beside it.
2. Paste each value after its `=`, without quotes:

   ```
   NBS_GOOGLE_CLIENT_ID = 1234567890-abc.apps.googleusercontent.com
   NBS_GOOGLE_CLIENT_SECRET = the secret
   ```

3. Build again with `scripts/build.sh`, quit the app and open the new build.

## 8. Sign in

Open Settings › Cloud, choose Google Drive and press **Sign in with
Google**. Your browser opens Google's sign-in: choose an account and allow
access. The tab then shows Disconnect under the Google Drive logo, and uploads go to an
"Openshot" folder in that Drive. **Drive folder** in the same tab names another
one; the app makes it with the first upload. It cannot use a folder you made in
Drive yourself, because it only sees what it put there. "Anyone with the link can view"
decides whether a new upload's link opens for anybody who has it or only for
its owner.

## If something goes wrong

- **The tab still shows Advanced.** One of the two values is empty, the app
  was not built again, or a client ID was typed under Advanced before: empty
  that field and press **Save**.
- **"Google did not accept this version of the app."** The secret does not
  belong to the client ID. Paste both again and build.
- **Google shows an error page and the app goes on waiting.** The client ID
  is wrong, or its client was deleted or is not of type Desktop app. Press
  **Cancel** in the tab, correct the ID and build.
- **Uploads stop after seven days.** The publishing status is still
  "Testing": see step 5.
- **A client nobody uses for six months** is deleted by Google, which writes
  to the project's owner first.

## Showing the app's name and logo

Google shows the name and logo on its sign-in page only after it has checked
them (brand verification). It asks for a home page on a domain of your own
and a privacy policy. Signing in does not wait for it: Google does not
require verification of an app that asks only for non-sensitive scopes.

## If Google shows a warning

Google may show a page saying that it has not verified the app. It is meant
for apps that ask for more than this one, so you may never see it. If you do,
check first that Data Access lists only `drive.file`.

## The keychain

The app keeps your sign-in in the login keychain. macOS lets only the app
that saved an item read it, and it knows the app by its signature. A build
without a signing identity is a new app to macOS after every build, so macOS
asks for your keychain password again the first time each new build needs the
sign-in: when Settings › Cloud is opened or a capture is uploaded. **Always
Allow** stops it asking for that build. A build signed with your
Apple Development identity (see Signing in the README) stays the same app
from one build to the next.

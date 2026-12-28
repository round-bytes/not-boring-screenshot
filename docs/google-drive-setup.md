# Set up Google Drive uploads

The app uploads to your own Google Drive through a small Google Cloud project
of your own: you make it once, it costs nothing, and it takes about ten
minutes. You need only the Google account whose Drive should hold your
uploads.

These steps follow Google's documentation as it read when this guide was
written, but they were not tried from start to finish at that time. Google
renames buttons and moves pages now and then: where a label differs, look for
the one that means the same.

## Why you use your own project

The app is open source, so a client ID and secret built into it could be read
by anyone, and Google itself says that a desktop app cannot keep its client
secret secret. One project shared by everybody would also put every user's
sign-in under somebody else's project, its limits and its review by Google.
With a project of your own, nobody else's credentials are involved: your
Drive is between you and Google, and you can switch the project off whenever
you like.

## 1. Create a project

1. Open the Google Cloud console at <https://console.cloud.google.com> and
   sign in. On a first visit, accept the terms.
2. Open the menu (☰) and choose **IAM & Admin › Create a Project**. The
   project picker at the top of the page offers a new project too.
3. Give it a name, such as "Screenshots", leave the rest as it is, and press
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
2. **App information**: any app name, since you are the only one who will
   sign in, and your own address as the user support email. Next.
3. **Audience**: choose **External**. Next.
4. **Contact information**: your address again. Next.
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
it: uploads then stop until you connect again. "In production" lets any
Google account sign in to your project, but only you have its client ID. If
the button cannot be pressed, Google wants something more on the Branding
page first: fill in what it marks there and come back.

## 6. Create an OAuth client of type Desktop app

1. Google Auth platform › **Clients › Create Client**.
2. **Application type**: **Desktop app**. Name it as you like, for example
   "Not Boring Screenshot", and press **Create**.
3. Google shows the client ID and the client secret. Copy both now, or
   download the file it offers: once that window is closed, Google does not
   show the secret again. If it is lost, make a new client.

## 7. Paste them into Settings

Open the app's Settings › Cloud and choose Google Drive. **Advanced** is
open already while no client ID is set; open it otherwise. Paste the client
ID and the client secret, and press **Save**. The secret field then says
"Saved": the secret is kept in your login keychain, never in a plain file.

## 8. Connect

Press **Connect**. Your browser opens Google's sign-in: choose your account
and allow access. The tab then says "Connected as" and your address, and
uploads go to a "Not Boring Screenshot" folder in your Drive. "Anyone with
the link can view" decides whether a new upload's link opens for anybody who
has it or only for you.

If you leave the browser waiting too long, the tab says so: press **Try
Again**. If the tab says "Google did not accept the client ID or secret",
the secret does not belong to that client ID: paste both again under
**Advanced**.

If the client ID itself is wrong, belongs to a client that was deleted, or
is not of type Desktop app, Google is likely to stop on an error page of its
own in the browser and never come back to the app, which goes on waiting;
**Try Again** would only repeat that. Press **Cancel** in the tab, correct
the client ID under **Advanced**, press **Save**, and **Connect** again.

### If Google shows a warning

Google may show a page saying that it has not verified the app. The app on
that page is your own project, and you are its only user. Open the details on
that page (usually a link named Advanced) and choose to go on to your app.
Because the project asks only for `drive.file`, you may never see this page.

## The keychain

The app keeps your sign-in in the login keychain. macOS lets only the app
that saved an item read it, and it knows the app by its signature. A build
without a signing identity is a new app to macOS after every build, so macOS
asks for your keychain password again the first time each new build needs the
sign-in: when Settings › Cloud is opened or a capture is uploaded. **Always
Allow** stops it asking for that build. A build signed with your
Apple Development identity (see Signing in the README) stays the same app
from one build to the next.

## Building the credentials in

If you build the app yourself, it can carry a client ID and secret to use
while Settings has none. Set the two build settings in
`apps/macos/Config/Local.xcconfig`, the file you copied from
`Local.xcconfig.example`, which is never committed:

```
NBS_GOOGLE_CLIENT_ID = <your client ID>
NBS_GOOGLE_CLIENT_SECRET = <your client secret>
```

What you type in Settings › Cloud › Advanced takes their place. Anybody who
has a copy of that build can read them from it, so keep such a build to
yourself.

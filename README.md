<p align="center">
  <img src="assets/logo.png" width="128" alt="Nitrate logo">
</p>

<h1 align="center">Nitrate</h1>

<p align="center">Ask your coding agent to make a video, then edit it, save it as an MP4 or post it to YouTube on your Mac.</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/msaeedsakib/nitrate" alt="MIT licence"></a>
  <a href="https://github.com/msaeedsakib/nitrate/releases/latest"><img src="https://img.shields.io/github/v/release/msaeedsakib/nitrate" alt="Newest release"></a>
  <img src="https://img.shields.io/badge/macOS-27%2B-black" alt="macOS 27 or later">
  <img src="https://img.shields.io/badge/Swift-6-F05138" alt="Swift">
</p>

![A list of videos in Nitrate, including everyday explainers and short films about trams](images/videos.png)

## What you can do

Nitrate is free and open source. You talk to your coding agent as usual. It makes each scene as a web page and sends the video to Nitrate.

Watch the video, move scenes around, trim them or change the captions. You can adjust colours, words, pictures and anything else your agent made editable. Add your own clips and sounds, or go back to an earlier version. Your edits stay when the agent makes more changes.

![Nitrate’s editor showing a vertical video about how a vending machine works](images/editor.png)

Save a vertical or horizontal MP4 at 1080p and 30 or 60 frames a second. Your videos live in `~/Movies/Nitrate`.

You can also connect your YouTube channels and tell the agent about each channel’s subject, language and style. Review the title, description and thumbnail, then post the video or schedule it for later.

![YouTube details in Nitrate, including the video title, description, tags and thumbnail](images/form.png)

Nitrate keeps keys and sign-ins in the macOS Keychain. It doesn’t track your usage.

## What you need

- A Mac with Apple silicon and macOS 27 or later.
- A coding agent that supports MCP, such as Claude Code or Codex.
- Optionally, a Google AI Studio key to generate pictures, clips, music and voice-overs. Google may charge for these depending on your account and the models you use.
- For YouTube, your own Google API client. It’s free to make one using the steps below.

You can make, edit and save videos without either Google service.

## Install

Download `Nitrate-<version>.zip` from the [newest release](https://github.com/msaeedsakib/nitrate/releases/latest). Unzip it, move Nitrate to your Applications folder and open it.

**The first time you open Nitrate**, macOS blocks it because it’s signed without a paid Apple developer account. Close the warning and open **System Settings > Privacy & Security**. Scroll down to **Security**, click **Open Anyway** and enter your Mac’s login password. The button is available for about an hour after you try to open the app.

For later versions, choose **Nitrate > Check for Updates…** and click **Update and restart**.

## Connect an agent

Keep Nitrate open and run the command for your agent in Terminal. You only need to do this once for all your projects.

**Claude Code**

```sh
claude mcp add --transport http --scope user nitrate http://127.0.0.1:47823/mcp
```

**Codex**

```sh
codex mcp add nitrate --url http://127.0.0.1:47823/mcp
```

For other agents that support MCP over streamable HTTP, use `http://127.0.0.1:47823/mcp`. Only this Mac can reach that address.

You’ll find the same commands on the **Connect an agent** page in Nitrate. You can close the window while your agent works, but keep Nitrate running. If you quit and reopen Nitrate, you may need to run `/mcp` in Claude Code to reconnect.

Try asking your agent for a video like this one.

> Make a 20-second vertical video in Nitrate explaining why a kettle switches itself off. Show where the steam goes, draw the switch in close-up and add captions.

## Google AI Studio key (optional)

Open [Google AI Studio](https://aistudio.google.com/apikey), sign in and accept the terms if asked. Copy the key that’s there or click **Create API key** to make one.

In Nitrate, open **Settings** (Command-comma), paste the key under **Google AI Studio key** and click **Check and save**. A new key can take a minute to work.

## YouTube client (only for posting to YouTube)

These steps are also in Nitrate’s settings.

1. In the [Google Cloud console](https://console.cloud.google.com/), open the project picker and click **New Project**. Name the project, click **Create**, then select it.
2. Open **APIs & Services > Library**. Search for **YouTube Data API v3**, open it and click **Enable**.
3. Open **Google Auth Platform > Branding** and click **Get Started**. Enter an app name, choose a user support email and click **Next**. Under **Audience**, choose **External** and click **Next**. Under **Contact Information**, enter your email address and click **Next**. Review Google’s policy, agree to it if you do, then click **Continue > Create**.
4. Open **Data Access > Add or Remove Scopes**. Select `https://www.googleapis.com/auth/youtube`, click **Update**, then **Save**.
5. Open **Audience**, click **Publish app** and confirm. Check that the status says **In production**. While it says **Testing**, Google ends each sign-in after seven days.
6. Open **Clients > Create Client**. Choose **Desktop app** as the application type, give it a name and click **Create**. Copy the client ID and client secret before closing the window.
7. In Nitrate, open **Settings**, enter both values under **Google API client** and click **Save**. Open **Channels > Connect a channel…**. Google will warn you that it hasn’t verified the app. This is the client you just made. Click **Advanced**, then follow the link to continue.

## Build from the code

You need the Command Line Tools for macOS 27. You don’t need Xcode.

```sh
xcode-select --install
```

```sh
git clone https://github.com/msaeedsakib/nitrate.git
cd nitrate
scripts/certificate
scripts/build release 0.1.1
```

Run `scripts/certificate` once. It makes your own signing certificate in the login Keychain. macOS will ask for your Mac’s password.

`scripts/build` signs the app with that certificate and puts it at `build/Nitrate.app`. The number is the version the app shows. The first build takes a few minutes.

Because your copy uses a different signing certificate, it can’t install updates from the releases here. Build it again to update it.

## Licence

[MIT](LICENSE)

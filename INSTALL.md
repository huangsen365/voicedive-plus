# Installing VoiceDive Plus with an AI agent

This page is written for the agent. If you are a person, open any AI agent that can run commands on your Mac and tell it:

> 帮我自动化安装 VoiceDive Plus，照着项目里的 INSTALL.md 一步步做完：https://github.com/huangsen365/voicedive-plus

> Install VoiceDive Plus for me and follow INSTALL.md in the project to the end: https://github.com/huangsen365/voicedive-plus

VoiceDive Plus is a menu-bar app for macOS that lets its user control the Mac by voice. It is a modified version of [VoiceDive by Kin Gao](https://github.com/KinGao294/voicedive), for noncommercial use only, and not published by the original author. Do not install from that address: it is the original, without DeepSeek.

## 1. Check the Mac

It needs Apple silicon and macOS 26 or later (`uname -m`, `sw_vers -productVersion`). If the Mac does not qualify, say so and stop.

## 2. Install

```sh
curl -fsSL https://raw.githubusercontent.com/huangsen365/voicedive-plus/main/scripts/install.sh | sh
```

You are welcome to read [the script](scripts/install.sh) first. It downloads the latest release, checks the signature, copies `VoiceDive Plus.app` into Applications and opens it. No `sudo`, no password, no change to system settings. The same command updates an existing copy. The original VoiceDive may stay installed; VoiceDive Plus closes it when it starts, because both listen for Q + Space.

The last lines say how it went: `INSTALLED`, `UP TO DATE`, or `NOT INSTALLED` with the reason.

It needs the network, writes to `/Applications` and opens an app. If your commands run in a sandbox that forbids this, ask the user to allow this one command.

If you cannot run commands on the user's Mac at all, for example as a chat window or an agent in the cloud, say so. Give them the [download](../../releases/latest/download/VoiceDive-Plus.zip) and these steps: unpack it, drag VoiceDive Plus into Applications, open it, and when macOS stops it, choose System Settings > Privacy & Security > Open Anyway.

## 3. Hand over to the user

After an update, or `UP TO DATE`, everything is still set up: say so and stop here. After an update macOS may ask whether VoiceDive Plus can read its key in the keychain. Tell the user about it; they enter the password of their Mac themselves and click Always Allow.

After a first installation the setup window is open, and three things are left that only the user can do. Finish by telling them these, in their language:

1. **Permissions.** The setup window asks for the microphone, screen recording and accessibility. The user turns each one on in System Settings.
2. **A model.** Either DeepSeek: paste a key from [platform.deepseek.com](https://platform.deepseek.com) and choose Flash or Pro. Or OpenRouter: click the button, sign in and approve in the browser. The account needs a small balance.
3. **Talk.** Hold Q, tap Space, and say "Scroll down" or "往下滑".

Please do not:

- click permission dialogs for the user, or change the privacy database;
- ask for a password or an API key in the chat. A key goes straight into the setup window, which stores it in the keychain;
- switch off Gatekeeper or remove quarantine flags. The app is signed with a certificate of its own and Apple has not notarised it. If macOS refuses to open it, the user can allow it under System Settings > Privacy & Security > Open Anyway.

## 4. If something goes wrong

| What you see | What to do |
|---|---|
| The download did not work | Check the network or proxy, then run it again. |
| Does not carry the signature of VoiceDive Plus | Stop, and tell the user. |
| Q + Space does nothing | The accessibility permission is missing, or the cursor is in a password field. The play button in the small window works too. |
| It cannot see or click | A permission is missing: right-click the small window > Permissions & Connection. |
| No icon in the menu bar | macOS hides icons when the menu bar is full. A right click on the small window opens the same menu. |

To build it yourself, Apple's Command Line Tools are enough (`xcode-select --install`):

```sh
git clone https://github.com/huangsen365/voicedive-plus.git && cd voicedive-plus && scripts/bundle-plus.sh && open "build/VoiceDive Plus.app"
```

The first build makes a signing certificate in `~/Developer/voicedive-signing`. Keep that folder: macOS ties the permissions to it.

## Removing it

Quit it with a right click on the small window and move `/Applications/VoiceDive Plus.app` to the Trash. Its memory document and usage statistics are in `~/Library/Application Support/VoiceDive Plus`; ask the user before deleting that.

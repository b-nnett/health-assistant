# Health Assistant

![Health Assistant example](Docs/health-assistant-demo.png)

Health Assistant is a small iOS example app built to test [ChappieSDK](https://github.com/b-nnett/chappie-sdk) in a realistic SwiftUI client. It combines HealthKit summaries with a Chappie-powered chat interface, including local conversation persistence and image attachments.

## What It Shows

- iOS 26 SwiftUI app shell with Health and Chat tabs.
- HealthKit read authorization and Health-style metric cards/detail pages.
- ChappieSDK authentication, harness configuration, host tools, and non-streaming replies.
- Local SwiftData conversation persistence.
- Image sending from the chat composer for screenshots, meals, workout captures, and similar context.

## Setup

1. Open `HealthAssistant.xcodeproj` in Xcode 26 or newer.
2. Ensure the local ChappieSDK package is available at `../chappy-sdk/ChappieSDK`, or update the package reference in Xcode.
3. Replace the example bundle identifier if you want to run on a physical device.
4. Build and run on iOS 26 or newer.

This repo intentionally uses generic identifiers and does not include personal signing settings, local Xcode user state, or credentials.

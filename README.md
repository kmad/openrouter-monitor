# OpenRouter Monitor

A macOS menu bar app that displays your OpenRouter credit balance and usage.

Shows your current balance in the menu bar, with a dropdown breakdown of daily spend and per-model usage over the last 10 days. Refreshes every 5 minutes.

![screenshot](screenshot.png)

## Requirements

- macOS 12+
- Swift compiler (included with Xcode or Xcode Command Line Tools)

## Setup

Create a config file with your OpenRouter **Management API key** (not a provisioned key):

```
mkdir -p ~/.config/openrouter-monitor
echo "sk-or-..." > ~/.config/openrouter-monitor/api-key
```

Alternatively, set the `OPENROUTER_API_KEY` environment variable.

You can generate a management key at https://openrouter.ai/settings/keys.

## Build and Run

```
./build.sh
open OpenRouterMonitor.app
```

To install permanently:

```
cp -r OpenRouterMonitor.app /Applications/
```

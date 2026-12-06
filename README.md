# YUZU-98 Web (`yuzu98.ink`)

Static frontend, interactive Mainframe OS simulator, 7-chapter technical specification, and AI agent manifest for **YUZU-98 (Yuzu Heavy Industries)** on **Ink Mainnet (Chain ID 57073)**.

> **Smart contracts live in a separate repository (`yuzu98-protocol`)** to keep the Solidity audit scope (`5,370` custom nSLOC across 17 immutable contracts) completely isolated from static web assets.

## Live Pages

- **Home:** `https://yuzu98.ink/` (`index.html`)
- **Mainframe OS Terminal:** `https://yuzu98.ink/app.html` (`app.html`)
- **Technical Specification (7 Chapters):** `https://yuzu98.ink/docs.html` (`docs.html`)
- **Interactive Pitch Deck (12 Slides):** `https://yuzu98.ink/yuzu98_pitch_deck-v3.html` (`yuzu98_pitch_deck-v3.html`)
- **LLM / Agent Manifest:** `https://yuzu98.ink/llms.txt` (`llms.txt`)

## Repository Contents

| File | Description |
| :--- | :--- |
| `index.html` | Landing page with live 6-state on-chain SVG renderer preview (`YuzuRenderer` parity) |
| `app.html` | 10-desk Mainframe OS terminal (vault simulator, Strategy Factory, ROI calculator, markets, Claim Relay, security enclave, Ink 57073 specs) |
| `docs.html` | 7-chapter technical specification, Fences `F1–F8`, revert matrix, and deployment runbook |
| `yuzu98_pitch_deck-v3.html` | 12-slide interactive deck with playable unseal, hack-the-vault, and burn demos |
| `llms.txt` | Plain-Markdown protocol and agent manifest (`llmstxt.org` format) for AI agents and MCP tooling |
| `og.png` | `1200x630` Open Graph / X Card social preview image |

## Local Preview

Zero build steps or Node dependencies are required—every page is self-contained static HTML/CSS/JS. Open `index.html` directly in a browser or serve locally:

```bash
python3 -m http.server 8080
```

## Deployment (Cloudflare)

Connected directly to this repository on the `main` branch with no build command and root output directory. Pushing or committing any change to `main` automatically updates `https://yuzu98.ink`.

## Wiring Live Mainnet Contracts (Post-Broadcast)

`app.html` boots in client-side simulation mode by default (zero secrets or private keys stored in this repo). After broadcasting the frozen 17-contract suite on Ink, populate `YUZU98_LIVE_CONFIG.contracts` inside `app.html` and add the deployed contract addresses to `llms.txt` and `docs.html`.

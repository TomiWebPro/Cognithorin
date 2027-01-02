# Cardo

The frontend is called Cardo, and so is its Dart package. The repository is still `Cognithorin`, and the
application ids and binary names still say `cognithor_frontend`.

The official Flutter GUI for [Cogito](https://github.com/TomiWebPro/Cognithor)
— a unified gateway for routing requests to multiple LLM providers (OpenAI,
Anthropic, OpenRouter, Ollama, and custom endpoints).

The app talks to the Cogito REST API: it logs in with a JWT, lists agents,
shows each agent's world (open tabs, rebuilt context, notes, diary, simulated
time and alarms), and edits settings, providers, models and app installs.

> **Frontend product vision:** [VISION.md](./VISION.md)
> Cardo is the human-facing agent-world observer and communication surface: live inference, complete agent state, mailbox, UI equivalents for communication tools, per-app settings, and existing confirmation gates—not merely an admin panel or chat client.

---

## Requirements

- Flutter 3.47+ (stable) and Dart 3.12+
- A running Cogito backend (default `http://localhost:4464`)

## Quickstart

```bash
flutter pub get

# Web (recommended for desktop review)
flutter run -d chrome --web-port 8901

# Or build a release bundle and serve it
flutter build web --release
python3 -m http.server 8901 --directory build/web
```

Open the page and either let auto-detect find the backend, enter its host/port
in **Manual Entry**, or paste the backend's onboarding passkey. On an HTTPS page
an entered host/port is probed over HTTPS, and a full `https://host:port`
address is kept as typed.

> Browsers block mixed content: if the UI is served over HTTPS, the backend must
> also be reachable over HTTPS (for example behind a reverse proxy that serves
> the bundle and forwards API paths to the backend on one origin).

## Appearance

**Settings > Connection > Appearance** chooses the app's look: *Default*,
*Apple Default* or *Default Premium*. All three follow the system's light or dark
mode, and the choice is saved on the device. Each look is a skin over the shared
component themes in `lib/theme/app_theme.dart`; the two added ones live in
`lib/theme/theme_apple.dart` and `lib/theme/theme_premium.dart`, their dashboard
headers in `lib/dashboard/look_header.dart`.

## Language

The app is available in English, Simplified Chinese, German and Japanese. It
follows the system's language and falls back to English;
**Settings > Connection > Language** sets one for this device. Text that comes
from the backend, such as app descriptions and error details, stays as the
backend sends it.

Texts live in the source in English, inside `tr('...')`, with values as
arguments: `tr('Failed: {0}', [error])`. Their translations are in
`lib/l10n/strings_zh.dart`, `strings_de.dart` and `strings_ja.dart`, keyed by the
English text. `test/widget/app_language_test.dart` fails when one is missing or
left over.

## Experimental mode

Off by default. **Settings > Connection > Experimental mode** shows one of two
things. The choice is saved on the device; switching the mode off brings the
chosen appearance back.

- **1999 look**: the whole app in that look. It lives in
  `lib/theme/theme_1999.dart` and `lib/dashboard/cast_poster.dart`, its fonts and
  their licence in `assets/re1999/`.
- **Find models**: in Settings, Models, the list of what each provider offers
  right now, the most used first, with a short description, context and price.
  It can be searched and filtered by what a model makes (chat, images, video,
  audio) and by its size (flagship, 2nd flagship, Flash, Flash-Lite); one tap
  adds or removes a model. The same list opens wherever an agent gets a model,
  also from the model's name in Cursus. Programs such as Ollama or LM Studio that
  run on the backend's computer are found and connected there as well.
- **Cursus**: a full-screen view of all agents at work, opened with the round
  button above the agent list. Each agent is a strand twisting around the middle
  of the screen; thickness, brightness and calm follow the size of its model,
  the colour its maker. Once there are more than three or four, up to two of
  the lightest models fly beside them as comets, so at most six agents are on
  screen. Lines between two strands are messages. The line below the strands
  writes to any of them. A tap on a ball or a name opens that agent's chain of thought, what it has
  around it, and a place to write to it; what does not fit there is one tap away
  in Agent World. Whoever likes joins as one more strand, with a name and a
  colour of their own, in the middle and never as a comet. A tap anywhere else
  opens the settings and the way back. Up to four programs that run on the same
  computer, such as ComfyUI, Ollama or Kokoro, stand aside as quiet stars. While
  an agent uses one, a line leads to it and it moves in its own way: a picture
  comes out of noise, a voice swings, a model lets light run along its mark.

Chinese the view is called 星轨.

Cursus with made-up agents, in its two styles:

![Cursus, strands made of particles](docs/orbit/particles.jpg)

![Cursus, strands made of lines](docs/orbit/lines.jpg)

Cursus lives in `lib/orbit/`: `orbit_feed.dart` reads the agents and the events of
their runs, `orbit_trail.dart` and `orbit_words.dart` turn those into plain
sentences by fixed rules, `orbit_engine.dart` moves everything and
`orbit_painter.dart` draws it. With **Plain words by a light model** switched on,
`orbit_rewriter.dart` asks the backend (`POST /agents/{id}/plain-words`) to reword
thoughts with a light model of the agent's own provider; a backend without that
endpoint leaves the fixed rules in place. A message to an agent starts a run
(`POST /agents/{id}/runs`) and waits while one is under way; a note
(`POST /agents/{id}/notes`) reaches an agent in the middle of its work. The stars are in `orbit_star.dart`
and come from `GET /local-services`, which only the administrator may ask;
without an answer there are none. The marks in `orbit_marks.dart` and
`orbit_star_marks.dart` come from simple-icons and lobe-icons, see
`lib/orbit/MARKS_LICENSE.txt`; makers without one get a neutral mark.

## Build targets

```bash
flutter build web --release        # build/web
flutter build linux --release      # desktop
flutter build apk --release        # Android (release config still pending)
```

## Checks

```bash
flutter analyze lib
flutter test
```

## Repository layout

```
lib/
  dashboard/           Agent cards + Agent World (tabs, context, memory, time)
  onboarding_screens/  Connect (manual / QR / passkey) and login
  settings/            Agents, apps, models, providers, security, connection
  services/            ApiClient, backend connection/health, cache, encryption
web/                   Web shell assets
test/                  Widget tests
tool/                  Visual-check harness (visual_backend.py)
```

## Documentation

- [VISION.md](VISION.md) — product principles
- [ACHIEVING_VISION.md](ACHIEVING_VISION.md) — capability roadmap
- [CAPABILITY_PLUGIN_API.md](CAPABILITY_PLUGIN_API.md) — app/capability contract
- [UX-REVIEW.md](UX-REVIEW.md) — running visual/UX review log

## Contributors

- **zyyandrop** — frontend engineer

## License

MIT License with Geographic Use Restriction Addendum v1.0 (MIT + GURAv1).
See [LICENSE](LICENSE) in the backend repository for the full terms.

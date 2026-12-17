# Testing checklist (manual, in-game)

Run every change through the game before release.

## Tidy
- Mixed item types leave in one trip when possible.
- A spot that fails is skipped for 5/10/30 minutes.
- Full containers show a warning at 90% with a 10-minute cooldown.
- In-use and crafting items are skipped.

## Tap first
- A thirsty survivor with a bottle drinks it even if a tap is near.
- A non-dying thirsty survivor uses a tap within 25 tiles first.

## Tidy priority (server)
- Marking an item in a nested container, world container, or another player's inventory toggles correctly.
- A missing item logs a clear message with coordinates.

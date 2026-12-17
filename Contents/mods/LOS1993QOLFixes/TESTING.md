# Testing checklist (manual, in-game)

Run every change through the game before release. Turn on the debug sandbox option (or set `LOS.QTidy.debug = true` in the Lua console) to see the log lines.

## Tidy hooks

### Approach side search and failed-side memory
1. Put a mess next to a wall or blocked side.
2. Let a survivor tidy it.
3. Check that they approach from a free side or corner.
4. Break line of sight or block the used side, then repeat.
5. Check the log for "will try another side".
6. Check that the failed side is skipped for 5, then 10, then 30 minutes.

### Mixed loads and priority
1. Put mixed items on one floor square or in one container (pencils, magazines, cans).
2. Check that the survivor takes more than one item type per trip.
3. Mark one item as tidy priority. Check that it is taken before food.
4. Put food and non-food in the base. Check that food goes first.
5. Check that main-storage items go before the rest.
6. Check the "TIDY DEBUG choose ... picked" log line.

### takeMore (one source, several destinations)
1. Put items that belong in different places into one container.
2. Check that the survivor empties what fits in one trip.
3. Check that each item arrives at its own destination.

### Unreachable mess
1. Put a mess in a locked or blocked room.
2. Let a survivor try it twice.
3. Check the log "couldn't get to the mess" and the growing skip time.
4. Check that other survivors also leave it alone for that time.

### rightFor and deadCold
1. Mark a container as main storage. Check that its items are sorted into marked boxes.
2. Put perishable food in a fridge or freezer with no power.
3. Check that the food is moved to the shelves.
4. Check that other fridges without power are not chosen as destinations.

### stowed (floor items)
1. Put loose items on the floor.
2. Check that the survivor puts them in their backpack when they fit.

### Expiry-first food
1. Put fresh and nearly rotten food together.
2. Check that the nearly rotten food is hauled first.

## Crafting flags
1. Start a craft that uses a tool and ingredients (ISCraftAction).
2. In the Lua console or with a debug inspection, check that the used items have `LOS_InUse = true` and `LOS_Crafting = true`.
3. Let a tidier run while the craft is active. Check that tidy skips those items.
4. Finish or cancel the craft. Check that both flags are cleared.
5. Check that tidy can take the items again.
6. Repeat for ISHandcraftAction and ISAddItemInRecipe.

## Tap first
1. Make a survivor thirsty but not dying. Put a working sink within 25 tiles.
2. Give the survivor a bottle of water. Check that they drink from the tap first.
3. Let thirst reach the dying level with the bottle in hand. Check that they drink the bottle.
4. Cut off the water. Check that the survivor drinks the bottle or a stored drink.
5. Check the log line "drinks from the tap within reach first".
6. Check that a survivor outside the 25-tile range does not use the tap-first rule.

## Tidy-priority lookup (server command)
1. Mark an item in the player's inventory as priority. Check for the PriorityToggled message and the log line.
2. Put the item in a bag, then in a container. Mark it again. Check that the server finds it through the nested container.
3. Put the item in a world container on the ground. Mark it. Check that the server finds it.
4. Move the item just before marking it. Check that the nearby-square fallback still finds it.
5. In multiplayer, mark an item that is in another player's inventory. Check that the server finds it.
6. Remove the item before marking it. Check the log "item ... not found (square=x,y,z)".
7. Confirm the mark can be cleared with the same action.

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

## Boxes of cans
1. Put a box of canned food (for example `TinnedBeans_Box`) in the group's storage. Remove all loose cans and other food from the base. Check that the food count in "Your base" includes the box: each box counts as 6 sealed cans (about 1.2 food and 6 meals). Check the log line "QOL SUPPLY boxes in the base".
2. Give a survivor a can opener or a sharp knife, make it hungry, and leave only the box as food. Check that it takes the box, opens it into 6 cans, opens one can and eats it.
3. Make a survivor hungry while it carries a box of cans. Check that it opens the box and eats a can.
4. Put a box of canned food in the kitchen and no other food. Let the cook make a meal with a can (for example a bowl of beans with a bowl in the kitchen). Check that the cook opens the box into cans, opens one can, and uses it for the meal.
5. Put a box of cans and some non-food items on the floor in the base. Check that tidy takes the box first (food priority) and puts it with the dry food.
6. Check the log lines "QOL CANS" for each opened box and can.
7. Put a box of a drink (for example `CannedMilk_Box`, `CannedFruitBeverage_Box` or `WaterRationCan_Box`) in the group's storage. Remove all other drinks. Check that the water count in "Your base" includes the box: each box counts as 6 drinks. Check the log line "QOL SUPPLY boxes in the base".
8. Make a survivor thirsty and leave only a drink box as drink. Check that it takes the box, opens it, opens one drink and drinks it.
9. Make a survivor thirsty while it carries a drink box. Check that it opens the box and drinks from it.
10. Check that a survivor with a drink box keeps it as its water kit and does not ask for water.
11. Put a drink box in the kitchen with a cooking recipe that uses it (for example milk in pancakes). Check that the cook opens the box and uses one drink.
12. Put a drink box and non-food items on the floor. Check that tidy takes the box first.

## Boxed supplies (first aid, jars, nails, tools)
1. Put a `BandageBox`, `AntibioticsBox`, `SutureNeedleBox`, `CottonBallsBox` and `ColdpackBox` in the group's storage. Remove loose bandages and other medical items. Check that "Your base" counts the contents: `BandageBox` gives 12 bandages, the other boxes give their number of medical items. Check the log line "QOL SUPPLY boxes in the base ... bandages ... medical".
2. Make a survivor bleed and give it a `BandageBox` (or `AdhesiveBandageBox`) in its inventory. Check that it opens the box, then bandages the wound with a loose bandage. Check the log line "QOL BOX ... opens ... for bandage".
3. Make a survivor with a deep wound and a `SutureNeedleBox` but no loose suture needle. Check that it opens the box and then stitches.
4. Make a survivor have an infected wound and an `AntibioticsBox` but no loose antibiotics. Check that it opens the box and then takes the antibiotics.
5. Remove loose bandages from the base, keep a `BandageBox` in storage, and make a survivor need bandages. Check that it takes the box from storage instead of asking for bandages. Check the log line "QOL BOX ... takes ... as bandages".
6. Put a `BoxOfJars` in the kitchen and leave vegetables and water for `MakeJar`. Check that the cook opens the box with `OpenBoxOfJars`, then makes the jar.
7. Give a survivor a `NailsCarton` in its inventory and set it to build a wall or board a window. Check that it opens the carton into 12 `NailsBox`, then opens a box into 100 nails and builds. Repeat with the carton in the group's storage and none carried: check that the survivor goes to the storage, opens the carton there, keeps one `NailsBox`, puts the other 11 boxes back in the storage container, then opens the box it kept and builds. Check the log lines "QOL BOX ... carton of nails" and "QOL BOX ... puts 11 spare boxes of nails back".
8. Check that a `DuctTapeBox` or `BatteryBox` is sorted into its normal storage place. Check that the base mod values it at 12 times one loose roll or battery (for example in trade or board pay).

## Protected item mark
1. Right-click an item in your inventory or an open container and choose "Protect from tidy". Check for the "Protected from tidy." halo note and the log line.
2. Let a survivor tidy the room. Check that they leave the protected item where it is, both in a container and on the floor.
3. Check that other items in the same container or room are still tidied.
4. Choose "Remove tidy protection" on the same item. Check for the halo note and that tidy now moves it.
5. Save and load the game. Check that the mark is still on the item.

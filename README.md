# Better Chores – A Last Ones Standing Submod

**Current version: v5.2** · Project Zomboid Build 42 (42.21+) · Single player

> **Disclaimer.** I do not own the original mod. These modifications are a tribute to it, and they probably do not reflect JGUAR's original design.
>
> Thank you, JGUAR, for making a mod I loved so much that it made me want to learn how to modify it.

## Requires the original mod

This is a **submod**: it does nothing on its own.

- Original mod: [Last Ones Standing - The 1993 Survivors](https://steamcommunity.com/sharedfiles/filedetails/?id=3830310103) by JGUAR (Workshop id `3830310103`, mod id `LastOnesStanding1993`).
- The original must be **installed, enabled and loaded before** Better Chores in your mod list.
- Steam Workshop page for this submod: [Better Chores](https://steamcommunity.com/sharedfiles/filedetails/?id=3855988590) (Workshop id `3855988590`, mod id `LOS1993QOLFixes`).

## What it does

Better Chores makes the survivors in your base smarter about everyday work. They waste fewer trips, put things where they belong, eat and drink what makes sense, keep the stock you ask for, and **never scavenge, build or take furniture apart unless you tell them to**. When they are stuck, they say why and ask you.

---

## Features

### Putting things away (tidying)

- **One piece of furniture per trip, any destination.** A survivor empties one container (or one floor spot) at a time and carries everything to wherever each item belongs, instead of walking back and forth per item.
- **Food and main storage first.** Food is tidied before anything else, then the main storage, then the rest of the base.
- **Extra items on the same trip.** If there's room in their hands and bags, they pick up more misplaced items along the route (within a few tiles of the same standing spot) before walking to storage.
- **Floor items go into the backpack** first so they can carry more per trip.
- **Unreachable spots are left alone.** A spot they can't reach is remembered and skipped for a while instead of being retried forever. These memories expire after a game day, so nothing gets ignored for good.
- **Protect from tidy.** Right-click an item to keep survivors from moving it. Works for items on the floor, in furniture and in vehicles.
- **Tidy priority for single items** and **tidy zones**: mark rooms as zones and only the messes inside them (floor and containers) are tidied.
- **Room tidy priority** *(v5)*: set any room to Low, Medium, High or Critical in the plan window. Survivors clean that room first and store non-food items there first; an item already sitting in a priority room that accepts it stays put (no second trip). Food always goes to its proper container.
- **Tell everyone to tidy at once** from the base menu.
- **Crafted and in-use items are left alone.** Items being used in a crafting action are skipped, and equipped items are never taken.
- **Tools go back to tools storage** after a job instead of staying in a survivor's pockets.
- **Full destination?** They make room there first, or pick the next valid container.
- **Fridges and freezers for perishables.** Perishable food goes to a working fridge or freezer that has room. If the power dies, food in a dead fridge or freezer is moved back onto shelves.
- **Hard-to-reach containers:** they try other sides and corners of the furniture, remember which sides failed, and wait briefly for a blocked route before retrying.
- **Spoiling food moves first.**
- **"Storage nearly full" warnings** for your own main or marked storage, at most once per scan.
- **Big bases stay smooth:** the base is looked over a few milliseconds at a time, and the expensive checks are spread across frames.

### Base setup plan window *(v5)*

- **Select several:** switch on "Select several" and click containers or beds. Click a row header to toggle that mark for all selected ones.
- **Copy / paste marks** from the picked container to everything selected.
- **Auto-mark by contents:** let the selected containers be marked by what they already hold.
- **Clean stale marks** that point at furniture that no longer exists.
- **Undo / redo** the last 10 mark changes (More... > Undo last mark change / Redo last mark change).
- **Search box:** find a container, room, custom name, item name or item type. "Show only this room" filters the list.
- **Rooms:** click a room on the plan, or open More... > Rooms..., to select it, select all its containers, rename it, or set its tidy priority. Custom room names show in plan labels, menus and search.
- **"All storage in this room holds..."** sets every container in the room to one or several item types at once; "Clear marks for this room" removes them.
- **Room outlines** show tidy-priority colours, and room labels stay on top.
- The main storage is drawn with a star so you can always spot it.

### Expand your base *(v5.2)*

- **Right-click > Your base > Expand an area:** draw a rectangle that touches the base and it is added to it, so a base can grow into any shape.
- Parts that together make one plain rectangle are merged into a single part.
- The base outline shows as **one shape**, both on the ground and in the plan window.
- **Your base > Undo last area change / Redo last area change:** up to 10 steps, kept in the save.

### Building only when you say so

- **Walls** go up only while work is started in the base blueprint (Walls tab), or when you give the order.
- **Windows** are boarded only when you switch it on in the blueprint or give the order.

### Quiet chores *(v5)*

- **At night** (21:00 to 6:00 by default) survivors don't start chopping, sawing, building walls, boarding windows or taking furniture apart **on their own**. A direct order still goes ahead.
- **With zombies close by** (20 tiles by default), nobody starts loud work, orders included, until the zombies leave. Quiet chores such as tidying carry on.
- Quiet hours and the zombie distance are sandbox options.

### Who's doing what *(v5)*

- **Right-click > Your base > Who's doing what** opens a window listing every survivor, their current job or chore, and **why they're stuck** if they are: waiting for your answer about materials, keeping quiet, a spot they can't reach, and so on.
- Stuck survivors are listed first, and the window refreshes every second.

### Base map

- The Farm tab shows crops that are already growing outside your marked plots, so existing gardens aren't invisible.

### Materials to keep on hand

- **Set stock targets** for logs, planks, drinks (in litres of any non-alcoholic drink, filled bottles included), bandages, disinfectant and fuel: right-click > Your base > Materials to keep on hand.
- **Chopping, sawing and fetching water stop at the target** and resume when the stock drops below it.
- **Bandages and disinfectant** are sought while below target.
- **Fuel:** while stock is at or below the target, the upkeep chore won't take petrol cans out of storage. Generator repairs, connecting and starting, siphoning, pumping and borrowing still work normally.
- Counts include the main storage, every other base container, the floor and woodpiles.
- Defaults: 20 logs, 40 planks; no limit for the rest.

### No scavenging unless you say so

- **When a job runs out of something, the survivor tells you what's missing and asks** what to do. The answers sit at the top of their talk menu.
- Covers every job that needs materials: building, cooking, gardening, fuel, mending, vehicles, planks, cleaning, salvage, walls and barricades. Planks, cleaning and salvage also ask about a missing saw, bleach, mop or hammer. Walls and barricades name the job and exactly what it needs.
- **Use what's in the base:** they search every other base container, not just the main storage.
- **Scavenge:** they go out looking. For planks or nails, they may take apart furniture **near** the base, never inside it.
- **Wait for materials:** they don't scavenge, and ask whether to keep waiting for you to bring some.
- **Out of logs:** they offer to chop the nearest trees (three trees, then back to work). If the trees are more than 100 tiles away they tell you and ask first.
- **Material trips stay within 100 tiles** of the base. If nothing is found in that radius, they tell you how far they'd need to go and ask permission.
- An answer lasts one game day, and the group asks one question at a time.
- Furniture inside the base is **never** taken apart for materials unless you order it.

### Food and drink

- **Food counts include every base container**, so survivors don't claim they're out of food while the pantry is full.
- If group storage has no food or drink, they look in every other base container.
- **The cook uses raw food closest to spoiling first**, so stale food is used before it goes bad. Rats, mice, worms and cockroaches are left alone as food or ingredients while real food exists.
- **A working tap comes first:** thirsty survivors drink running water within reach before using bottles or stored drinks. If the tap can't be reached, is on another floor, or they're very thirsty, they drink from their own bottle. This rule applies to **every** survivor, not only your group.
- No water request while a working tap, a carried drink or a stored drink is available.
- **Water reserve:** when stored drinks are below target and there are empty bottles, survivors fill spare bottles from a tap or well.
- **Food about to spoil is cooked** *(v5)*: when nobody is ordered to cook, an idle survivor on chores takes it up between jobs, soonest-to-spoil first, and stops when nothing else is about to go off. How many days count as "about to spoil" is a sandbox option.
- Non-spoiling ready-to-eat meals are stored with cans and dry food; spoiling ones go to use-first space.

### Boxes and supplies

- **Boxes of cans and drinks count as supplies** (6 sealed cans each). Tidying treats them as food. Survivors open a box when they need its contents, and the cook opens one for a recipe, but only boxes of cans it can actually cook.
- **First aid boxes** count in base stock; survivors open a carried box of bandages, suture needles or antibiotics when the loose item is missing.
- **Box of jars:** the cook opens it when a recipe needs jars.
- **Carton of nails:** a survivor opens a carried carton or one in base storage, keeps one box of nails, and puts the spare boxes back.
- **Boxes of duct tape or batteries** count as 12 loose items for barter and payment.

### Survivors and their gear

- **No sledgehammer as a weapon**, ever. If a set-aside weapon is a sledgehammer, another melee weapon is picked instead.
- **Real weapons first:** survivors prefer melee weapons that aren't tools or chore items.

### Other changes

- A burn chore is cancelled if the body it was meant to burn has been moved.
- Bodies that can't be dragged are left alone, and the base is scanned for them in the background.
- Warnings when base food or water runs low.
- **Pathfinding:** wait for blocked routes, try sides and corners, skip sides that failed, and retry only after a pause, which stops endless failed walks and water checks.
- **Base settings survive death:** marks, beds, walls, plots, pens, storage, targets and scavenging answers are kept when you die and continue as a new character.
- **Better bed use:** injured or sick survivors get a bed first; a healthy survivor is moved out if needed. Patients already in the sick bay don't take other beds.
- **Morale:** a clean base with power gives a small hourly morale boost.

---

## Sandbox options

All under the page **"Better Chores - LOS submod"**.

| Option | Default | Range |
|---|---|---|
| Tidy priority (food, then main storage) | On | |
| Remember failed approach sides | On | |
| Drink from a working tap first | On | |
| Fridge and freezer priority for food | On | |
| Beds for the hurt and sick first | On | |
| Morale from a clean, powered base | On | |
| Keep a water reserve | On | |
| Quiet chores at night and with zombies near | On | |
| Quiet hours start | 21 | 0–23 |
| Quiet hours end | 6 | 0–23 |
| Zombie distance for quiet | 20 tiles | 0–60 |
| Cook food before it spoils | On | |
| Days left counted as about to spoil | 1.0 | 0.25–5.0 |
| Debug logging | Off | |

## Compatibility

- Most changes apply to your own group; the tap-first rule applies to every survivor.
- Safe to add to a running game.
- It replaces only **three** original files: `LOS_Tidy`, `LOS_Objectives` and `LOS_Cook`. Everything else hooks onto the original's functions, so most original updates keep working without changes.
- If the original updates one of those three files, this mod may need an update too. v5.2 is built on the original's **1.5** release.
- New lines survivors say are in English only.

## Repository layout

```
Contents/mods/LOS1993QOLFixes/42/
  mod.info                      mod id, version, requirement on LastOnesStanding1993
  media/sandbox-options.txt     sandbox options
  media/lua/client/...          UI: plan window, menus, chores window, area tool
  media/lua/server/...          behaviour: tidying, chores, food, water, materials
  media/lua/shared/...          shared helpers and translations
workshop.txt                    Steam Workshop description
preview.png                     Workshop preview image
```

Files named `LOSQ_*.lua` are this mod's hooks. Files named `LOS_*.lua` replace the original file of the same name.

## Credits

- **JGUAR**: Last Ones Standing - The 1993 Survivors.
- **AlfPacinos**: Better Chores.

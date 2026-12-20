# In-game test checklist

Test on a copy of a save. Check `console.txt` for lines with `[LOSQ]` and "error" after each test.

## 1. Tools go back after chores

- [ ] Put a hammer, saw and shovel in the base storage. Set chores on for a companion.
- [ ] Give a chore that uses a tool: chop wood, saw planks, clean a stove or barricade a window.
- [ ] Let the companion finish the chore and stand idle near the base.
- [ ] The tool is back in the tools storage, or in the main storage if no tools storage is set.
- [ ] If the companion has another weapon, the tool is not still in hand.
- [ ] A companion with only one tool as a weapon keeps it in hand.
- [ ] On a plain "follow" or "wait" order, the companion still puts away other fetched items.

## 2. Low-stock warnings

- [ ] Set "Food to keep on hand" to 14 days. Remove almost all food from the base storage.
- [ ] Stand near the main storage and wait for the next supply count, up to 1 minute.
- [ ] A note says "Food low: ... days left (aim 14 days)", or "less than a day left".
- [ ] The note does not show again within 10 minutes.
- [ ] Move more than 80 tiles from the main storage. The note does not show there.
- [ ] With "Drinks" target set, remove drinks below the target. A note says "Drinks low: ... of ... litres".
- [ ] With no Drinks target, keep fewer than 2 drink containers per person. A note says "Water low: ... containers left".
- [ ] Add stock above the limit. No warning shows.

## 3. Bandages, disinfectant and fuel targets

- [ ] Open right-click menu "Your base" > "Materials to keep on hand".
- [ ] The menu lists Logs, Planks, Drinks, Bandages, Disinfectant and Fuel, with current counts.
- [ ] Set Bandages to 10. With fewer than 10 at the base, a scavenging companion picks up bandages. With 10 or more, bandages are not a priority.
- [ ] Set Disinfectant to 5. It acts the same way while below 5.
- [ ] Set Fuel to 20 litres. Put a can with 10 litres in base storage. Make the generator low on fuel.
- [ ] The companion does not take the stored can while the base holds 20 litres or less.
- [ ] With fuel only in a car or at a pump, upkeep still fills the generator by siphoning or pumping.
- [ ] With more than 20 litres in base storage, upkeep may use stored fuel.

## 4. Answers kept after death

- [ ] Set base marks, storage, stock targets, food reserve and chore switches. Note each value.
- [ ] Trigger a scavenging materials question, then answer it. Note the answer and any "go farther" permission.
- [ ] Die and continue as a new character. Recruit a companion.
- [ ] The base marks, storage, stock targets, food reserve and chore switches are still there.
- [ ] Within a day of the old answer, run the same chore with no materials in the base. If you answered "wait until we get some" before death, the new group does not ask again and does not go looking.
- [ ] If you gave a "go further" permission before death, a companion can still look past 100 tiles within a day, without asking again.

## 5. Water reserve

- [ ] Set "Drinks" target above current stock. Keep empty bottles in storage and a working tap in reach.
- [ ] A companion runs a water chore and fills the bottles. Stock rises toward the target.
- [ ] With target at or below current stock, no extra water chore runs.

## 6. Better bed use

- [ ] Hurt or infect a companion (low health). Fill all beds with healthy companions.
- [ ] On the next bed fill, the hurt companion gets a bed and a healthy one is moved out.

## 7. Morale boosts

- [ ] Clean the base fully (no stains) and keep power and lights on.
- [ ] Companion morale rises a little each hour. Check console.txt for MORALE bumps.
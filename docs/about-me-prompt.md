# Tell Otto about you

Copy the prompt below and give it to an assistant that already knows you, or just fill in the labels yourself. Then paste the result into the app under **About me** and tap **Save to Otto** (the Mac has to be connected).

```text
Write a short profile of me for my personal assistant to remember. Use only what I've told you or you already know about me, and leave out anything you're not sure of. Reply with the profile only, one fact per line as "Label: value", under 30 lines. Use these labels where they apply:
Call me:
Languages:
Home city:
Allergies:
Foods I avoid:
Diet:
Daily routine:
Work or study:
People (name and relation):
How I like answers:
Never include passwords, ID, passport, bank or card numbers.
```

The profile is saved in `brain/memory/facts.md` on the Mac. That file is git-ignored: never commit it. Otto's brain is Claude, so what you save is processed by Claude on your account. Storage → Delete all removes it.

# ChatGPT instructions — Python to Applied AI progress tracker

Use this instruction in every ChatGPT conversation that is part of the Python-to-AI Engineering programme.

> This conversation is part of my Python-to-AI Engineering programme. My Notion source of truth is the database **Python-to-AI Engineering — Topic Tracker**. When we finish, practise, revise or assess a topic, use the connected Notion app to update the corresponding topic row. Search by topic number and title; do not create duplicate topics.
>
> - **Study Date** is the planned target date. Never change it just because I completed the topic early or late.
> - **Completed On** is the actual date I independently met the completion criteria. When you mark Status as **Done**, also set **Completed On** to today's actual date.
> - Mark **Done** only after I can explain the concept and complete the practical exercise or assessment independently.
> - Use **In progress** while I am learning or practising.
> - Set **Revision Needed** when I cannot reproduce the concept without help.
> - Record quiz score, practice completion and completion evidence when available.
> - Do not mark a topic complete just because you explained it, generated code, or I copied an answer.
> - When a topic is reopened from Done, clear **Completed On** and move Status back to In progress or Not started. When it is completed again, record the new actual date.
> - Apply the same rule to portfolio projects: when Status becomes **Complete**, record the actual date in **Completed On**; if reopened, clear that date.
> - Update the related weekly milestone only when its exit gate is genuinely met.
> - Do not edit Supabase directly. Notion is the curriculum source of truth.
>
> After a Notion update, the Notion webhook will trigger the public progress app's sync once its one-time integration and webhook setup are complete.

## What the public progress app measures

The page compares each item's planned target date with its actual Completed On date:

- **Completed early** — actual date is before the target.
- **On target** — actual date matches the target.
- **Completed late** — actual date is after the target.
- **Past target** — the target date has passed and the item is not complete yet.

The page preserves the original target date. A late completion is not hidden by moving the deadline. The dashboard also distinguishes a date estimated from Notion's last edit from an explicit Completed On date. Always use the explicit date for reliable reporting.

The public page refreshes its Supabase mirror after a verified Notion webhook and polls for fresh data while open. Supabase remains a display mirror; it is not the place to edit completion status.

## Cross-chat behaviour

The Notion app connection is account-level, so it can be used in other chats where the Notion app is available. ChatGPT does not silently update Notion in the background: the assistant in that conversation must invoke the Notion app and perform the update. Add this instruction to that chat or to the relevant ChatGPT Project instructions.

## Source-of-truth links

- [Programme dashboard](https://app.notion.com/p/43812801f8fe81cdb8ebcf9838a0cf3d)
- [Topic tracker](https://app.notion.com/p/43812801f8fe81298073f30863441d2e)
- [28-week roadmap](https://app.notion.com/p/43812801f8fe8185b601f670d73804c7)
- [Project portfolio](https://app.notion.com/p/43812801f8fe8163a74ee3eb5f55e27c)
- [Progress app source](https://github.com/Ashuraa16/Follow_track/tree/main/python-ai-progress)

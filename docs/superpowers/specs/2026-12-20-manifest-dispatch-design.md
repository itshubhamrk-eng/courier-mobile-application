# Manifest & Dispatch on one screen — short design

## Intent
Staff make the truck's list (manifest) and send the truck (dispatch / THC) as two
separate screens today. The user wants both on one screen, with fewer taps.

## Decided with the user
- Manifest Create becomes **Manifest & Dispatch** for staff who may dispatch.
- Main button **Create and dispatch (n)**; small **Save only** link for when the
  truck is not there yet (that list is dispatched later from Manifest Finalize).
- Manifest Finalize and Quick Out Scan stay on the dashboard as they are.
- Trip details are optional and folded away.

## Approaches considered
1. **Two calls from the create screen (chosen).** POST /manifests, then
   POST /shipment-movement/dispatch with the same driver and vehicle. No backend
   change; the existing Finalize screen handles every follow-up.
2. New combined backend endpoint. Atomic, but a backend change and a deploy for a
   UI request.
3. After create, open the Finalize screen pre-filled. Still two screens; not what
   the user asked.

## Behaviour
- Without `MANIFEST_DISPATCH` the screen is unchanged (title Manifest Create, one
  "Create manifest (n)" button, no trip details).
- With it: title and dashboard/drawer label "Manifest & Dispatch"; a collapsed
  "Trip details (optional)" card: departure time (default: now when sent), fuel,
  driver advance, toll, other (₹, up to 2 decimals).
- Create and dispatch: one confirm, then the existing create (with out-scan and
  short notes), then dispatch. On success open `/thc?manifestId=<id>&done=1`,
  which shows the THC result with print and share, under a "dispatched" banner.
- Dispatch refused (e.g. out scan pending at a hub) or not answered: the manifest
  stays created; a dialog says so with the server's reason and an
  "Open Manifest Finalize" button to `/thc?manifestId=<id>`, where staff out-scan,
  retry, or see that it did go through.

## Builder's calls (mine)
- Driver OTP stays on Manifest Finalize only: it needs the manifest id and a
  picked staff account first, which the merged screen does not have.
- Save only keeps today's success message and stays on the screen.

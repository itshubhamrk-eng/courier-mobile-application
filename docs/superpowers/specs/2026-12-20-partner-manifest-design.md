# Partner booking to hub — short design

## Intent
A pickup / delivery partner (branch type PICKUP_DELIVERY_PARTNER) books shipments,
labels every package, puts them on a manifest to the hub by scanning every package,
and the hub receives that manifest package by package.

## Decided with the user
- Flow: book and print labels → manifest to hub, scanning every package → hub
  receives package by package.
- Printing to the TSC Alpha-3R over Bluetooth comes later; labels print as today.
- Hub receive package by package is the Receive work already on main (c5cbfcd).

## What changes (partner logins only)
- Partner dashboard gets the Manifest Create / Manifest & Dispatch tile when the
  role has MANIFEST_CREATE. The drawer and Manifests tab stay branch-only.
- On that screen, for partners:
  - "Scan every piece" is always on and its switch is hidden.
  - Rows change by scanning only. A ticked row can be tapped to take it off (and
    forget its scans); an unticked row cannot be ticked by hand; no Select all.
  - The typed box takes package labels like the camera (a scanner gun sends the
    same `<AWB>-NNN`), not a bare shipment no.
  - Create (and Create and dispatch) is refused while a picked shipment is
    missing packages: "Scan every package first: BK-1 (1 of 2)."
- The hub is preselected (the partner branch's assigned hub), as for branches.

## Approaches considered
1. Reuse Manifest Create with a partner mode (chosen): one screen, existing
   every-piece tally, create and dispatch already built.
2. A separate partner manifest screen: duplicate code for the same job.
3. Server-side enforcement only: the app would still let partners hand-tick.

## Outside the app
- Partner roles need MANIFEST_CREATE, and MANIFEST_DISPATCH so the hub can
  receive (the server only receives dispatched manifests). Set on the web.

## Builder's calls (mine)
- Branch logins are unchanged.
- Out scan is not recorded for partners (their branch is not a hub).

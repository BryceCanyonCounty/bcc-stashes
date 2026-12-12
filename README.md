# BCC Stashes for Feather

Portable, persistent storage chests built on Feather Core, Inventory, and Toolkit.
The original VORP resource is used only as a behavioral reference.

## First slice

- Use a chest item to position a translucent, terrain-grounded preview with the mouse;
  left-click confirms placement and Backspace cancels it.
- Persist position, owner, contents, and stable container identity.
- Synchronize placement/pickup and restore active chests after reconnect/restart.
- Support private owner-only and optionally shared storage.
- Validate distance, session, ownership, policy, capacity, and item identity server-side.
- Allow pickup only when the chest is empty, then reuse its record on later placement.

## Setup

Startup readiness: the list RPC is registered before database setup and returns
not_ready until initialization completes; clients retry within 30 seconds at
1600ms intervals. This avoids startup calls to an unregistered stash list route.
The scheduler/DB-boundary regression is tests/startup_readiness_spec.lua.

Run `sql/install_items.sql` after the Feather Inventory schema, then start:

```cfg
ensure feather-mysql
ensure feather-core
ensure feather-notify
ensure feather-inventory
ensure feather-toolkit
ensure bcc-stashes
```

Configure types in `Config.Chests`. Run `StashContractSmokeTest` in the server
console and `ToolkitContractSmokeTest` in F8. Live acceptance should cover place,
open, deposit/withdraw, non-empty pickup rejection, empty pickup, reconnect,
resource restart, two-player visibility, private denial, and shared access.

The rare `recovery_required` pickup result includes the persistent chest id and
is deliberately loud, preventing silent loss or duplication.

# iPhone Home over Tailscale

This extends CONTRACTS-7 §§4–5 and 9–10 for the live phone. On an ordinary launch, start on Home even with no saved Mac. Keep the explicit link, manual setup and recovery flows available. Show the real connection state before data arrives. Do not show zero counts as a substitute for an unanswered request. Keep existing data visible during reconnects. Offer a retry on Home and retry when the VPN comes up or the app returns to the foreground. Distinguish an absent Tailscale interface from a Mac that has not answered and from a refusal.

A preauthorized deployment can supply a short MagicDNS name, a temporary HTTPS port and a public certificate fingerprint. A fresh phone with the tunnel up can ask that one endpoint for a one-time invitation. No discovery outside Tailscale, redirects, cookies, credentials in the bundle or invite logging. On the Mac the temporary issuer must restrict access to the owner's approved untagged Tailscale node, recheck identity before granting, verify the live offer, the exact requesting device ID and machine, and stop after one approval or expiry. Do not replace someone else's live offer. This deployment makes no changes to the engine or protocol. A build without an issuer can still use saved hosts and explicit setup.

Use the existing durable pairing request, device key, signed handshake and pinned host. A retry or interrupted enrollment uses the same request. Never silently replace a saved host, a suppressed or rejected device, damaged storage, or a manual request. No new approval after a grant, even if revoked. Keep setup off the screen during automatic access. A user-opened link takes precedence over pending discovery.

Check no tunnel, changing networks, retry, refused or mismatched identities, late responses, interruption and reopening the durable record with a working workspace stream. Exercise first launch in the simulator, both appearances and VoiceOver labels. Verify the signed build separately from the physical phone and its VPN.

## Signed phone builds

XcodeGen must preserve the two public inputs for an authorized deployment. Pass `BASTION_HOME_ENDPOINT` (the Mac's short MagicDNS name and temporary port) and `BASTION_HOME_CERTIFICATE_SHA256` (the SHA-256 fingerprint of the issuer certificate in lowercase hex) as Xcode build settings. Check the processed `BastionHome` dictionary in the signed app before installation. Keep the actual values out of the shared project. The issuer is temporary and limited to the approved iPhone. Merely sharing a tailnet never grants access.

With neither input, use saved Macs as usual. On an empty phone, explain how to pair without claiming the Mac refused. Keep this separate from a real refusal. A later build without the temporary issuer must reconnect with the saved key and host without another invitation. Check the generated plist after XcodeGen, a first connection, an ordinary upgrade and the manual fallback.

## TestFlight

Merge work into `develop`. Promote to `staging` or `main` to ship. Both pushes and manual TestFlight builds use the two matching Actions secrets. These values are public in the shipped app. GitHub masks them in build logs. They identify the issuer and grant no access by themselves.

Validate both inputs before signing and compare the archived app's values before export. If either is missing, invalid or changed, stop before upload. A build check cannot verify a private Tailscale service. When the issuer changes, update the two values together before the next release. A new enrollment still needs a live, unexpired invitation for the approved phone. Saved pairings work after the issuer stops.

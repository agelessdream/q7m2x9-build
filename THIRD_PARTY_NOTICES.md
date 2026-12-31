# Third-party notices

## hotd0g / WQ Files

`App/Hotd0gShim.h` and `App/Hotd0gShim.m` are the `WQHotdog.h` / `WQHotdog.m` authorization implementation from kolbicz/WQFiles, itself derived from hotd0g by Simon Münch (lostfnm), Copyright (C) 2026, licensed under GNU GPL version 3 or later. Local ACE changes replace the former proof-of-concept shim with this robust implementation, give only this Objective-C translation unit ARC under the otherwise non-ARC target, provide local logging/localization/signing-identity support headers, and expose `ace_release_wq_grant` to return consumed sandbox-extension handles after use. ACE's Swift code uses WQ's directory-scoped grants to locate the official app container by its `Library/Preferences/com.sf.tf.plist`, retains only the grants needed for the transaction, and continues to perform payload construction, validation, atomic plist replacement and readback itself.

License: https://www.gnu.org/licenses/gpl-3.0.html

This internal iOS build is not distributed through the App Store. Redistributing ACE with these files requires compliance with GPL-3.0 and any other applicable terms.

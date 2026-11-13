# Apple account handoff

No App Store Connect changes are required to run the unsigned GitHub build.

Before distribution, an authorized account holder must arrange these items in the Apple team:
- Maintain Apple Developer Program membership, register com.qkwl3306art.pitchlab (or agree on a team-owned replacement), and create the matching app record.
- Accept applicable agreements and complete tax and banking details for paid in-app purchases.
- Create two non-consumables matching the app: com.qkwl3306art.pitchlab.trial7 (7-day Trial, zero price) and com.qkwl3306art.pitchlab.lifetime (Lifetime Unlock, CN¥1 in mainland China). Set app and product availability separately. Outside China the app shows Apple's localized price.
- Complete the storefront listing, public support and privacy URLs, age rating, privacy disclosures, regional declarations and any required China mainland or EU information.
- Arrange distribution signing and a provisioning profile for the registered bundle ID. Use an authorized role to upload the signed build and create a TestFlight test round only when authorized.
- In Sandbox/TestFlight check trial activation, 168-hour expiry, microphone stop, score and result retention, buy, cancel, restore, reinstall, refund and temporary offline behavior. Do not use the unsigned GitHub IPA for submission.
- Later, explicitly authorize review submission and select the tested build and first in-app purchases. Choose manual release if publication must wait for a separate decision.

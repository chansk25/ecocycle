# Smart Bin and Reward confirmation dialogs

The owner-approved confirmation layout uses a question title, a centered target
name/code panel, clear consequence text, a full-width action-specific Confirm
button, and an outlined red Cancel button. It uses the existing EcoDialog sizing,
scrolling and light/dark theme. There is one confirmation per action.

`lib/src/widgets/app_confirmation.dart` provides `showEcoConfirmation` and
`EcoConfirmationTarget`. Smart Bin lifecycle dialogs reuse the target panel
while retaining their existing asynchronous submission/error/account controls.
Other reviewed actions use the complete confirmation helper:

- Customer voucher redemption: item, point cost, validity and terms remain visible.
- Admin reward rule publishing/deactivation: selected category and the existing
  rate-approval/automatic-award warning are retained.
- Admin voucher publishing/deactivation: title, points, discount, minimum spend,
  validity and issued-voucher terms remain visible.
- Cancelling an active customer disposal QR: newly confirms that the code stops
  working, then calls the existing cancellation method only after acceptance.
- Refreshing an active disposal QR: newly confirms that the old code stops working,
  then calls the existing creation/replacement method only after acceptance.

Initial QR generation and generating after expiry do not prompt. Data refresh,
navigation, search and viewing details do not prompt. Editor forms already let
admins review before Save; an extra confirmation was not added to those forms.
The Home Collection and Marketplace flows were not edited.

The helper supports live invalidation plus a click-time eligibility check. QR
confirmation captures the authenticated owner, selected bin and session ID; it
cannot act on a replacement session or after logout, navigation away, or loss of
eligibility. A prompt guard prevents stacking QR confirmations. Server eligibility
and authorization remain authoritative. Reward screens retain their existing
post-confirmation account/epoch checks and backend calls. A decline performs no
mutation. Backend/database structures, rewards calculations, device authentication
and teammate persistence behavior are unchanged.

Files added/updated:

- `lib/src/widgets/app_confirmation.dart`
- `lib/src/screens/admin/admin_smart_bin_removal_dialog.dart`
- `lib/src/screens/admin/admin_rewards_page.dart`
- `lib/src/screens/admin/admin_reward_offers_page.dart`
- `lib/src/screens/customer/redeem_rewards_page.dart`
- `lib/src/screens/customer/dispose_page.dart`
- `test/smart_bin_disposal_page_test.dart`
- `test/reward_vouchers_page_test.dart`
- this guide.

Validation: **101 Flutter tests passed** across administrator bin actions,
customer disposal, rewards, vouchers and appearance. New functional cases cover
QR cancellation/refresh acceptance and decline, preserved active codes on decline,
stale-session/account invalidation, and voucher cancellation/account switching.
Flutter analysis and Git whitespace checks passed. No live SQL, deployment,
commit or push was performed. Hardware/AI behavior was not tested.

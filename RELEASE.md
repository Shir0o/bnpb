# BNPB Releases

All notable changes to the BNPB project are documented here.

## [1.35.9](https://github.com/Shir0o/bnpb/compare/v1.35.8...v1.35.9) (2027-01-01)


### Bug Fixes

* **privacy:** guard debugPrint calls and drop IDs from logs ([#497](https://github.com/Shir0o/bnpb/issues/497)) ([d49c2d7](https://github.com/Shir0o/bnpb/commit/d49c2d782181e69c2081a12d2431e6a916edb96b))

## [1.35.8](https://github.com/Shir0o/bnpb/compare/v1.35.7...v1.35.8) (2027-01-01)


### Bug Fixes

* **mcp:** override ws to ^8.23.4 (alerts [#2](https://github.com/Shir0o/bnpb/issues/2), [#3](https://github.com/Shir0o/bnpb/issues/3)) ([#495](https://github.com/Shir0o/bnpb/issues/495)) ([4915c89](https://github.com/Shir0o/bnpb/commit/4915c89b2f4b381a6773d02e2fe0c8178d6f0bbb))

## [1.35.7](https://github.com/Shir0o/bnpb/compare/v1.35.6...v1.35.7) (2026-12-31)


### Bug Fixes

* **privacy:** clean up share_plus and file_picker temp copies ([#493](https://github.com/Shir0o/bnpb/issues/493)) ([4eeee6c](https://github.com/Shir0o/bnpb/commit/4eeee6c58bc353471b54f2641a1cfe2e88991357))

## [1.35.6](https://github.com/Shir0o/bnpb/compare/v1.35.5...v1.35.6) (2026-12-30)


### Bug Fixes

* **ui:** fix dark-mode Save button contrast on Add Contact page ([#491](https://github.com/Shir0o/bnpb/issues/491)) ([a674902](https://github.com/Shir0o/bnpb/commit/a6749025e457fab2a148883a829ac95fae160abc))

## [1.35.5](https://github.com/Shir0o/bnpb/compare/v1.35.4...v1.35.5) (2026-12-30)


### Bug Fixes

* **ui:** close up the empty space on the Prayer diary ([#489](https://github.com/Shir0o/bnpb/issues/489)) ([69acc52](https://github.com/Shir0o/bnpb/commit/69acc5239b4e55e70cb189b1c0caa7d7d6ab0672))

## [1.35.4](https://github.com/Shir0o/bnpb/compare/v1.35.3...v1.35.4) (2026-12-28)


### Bug Fixes

* **privacy:** correct deviceId disclosure and freeze release gems (closes [#483](https://github.com/Shir0o/bnpb/issues/483)) ([#485](https://github.com/Shir0o/bnpb/issues/485)) ([d0eeea7](https://github.com/Shir0o/bnpb/commit/d0eeea7bda72df44f641226592181f2a188b0f01))

## [1.35.3](https://github.com/Shir0o/bnpb/compare/v1.35.2...v1.35.3) (2026-12-28)


### Bug Fixes

* **privacy:** harden logs, MCP delete, plists, and pin Maestro ([#482](https://github.com/Shir0o/bnpb/issues/482)) ([ac682a6](https://github.com/Shir0o/bnpb/commit/ac682a6429ff7a11d550efef59d4553c7c9ce6fe))

## [1.35.2](https://github.com/Shir0o/bnpb/compare/v1.35.1...v1.35.2) (2026-12-27)


### Bug Fixes

* **ui:** prevent compact contact row collapse on narrow screens ([#478](https://github.com/Shir0o/bnpb/issues/478)) ([d4d2984](https://github.com/Shir0o/bnpb/commit/d4d29840475b4deaf47ba837b6c4ca6bd6a91064))

## [1.35.1](https://github.com/Shir0o/bnpb/compare/v1.35.0...v1.35.1) (2026-12-27)


### Bug Fixes

* **privacy:** neutralize CSV formulas, guard log, harden db key chmod ([#476](https://github.com/Shir0o/bnpb/issues/476)) ([aa3b318](https://github.com/Shir0o/bnpb/commit/aa3b318fe9aa5dce8a3d2b92f00a1f4f3b9eb029))

## [1.35.0](https://github.com/Shir0o/bnpb/compare/v1.34.0...v1.35.0) (2026-12-26)


### Features

* **privacy:** re-lock app after backgrounding and stop local MCP server ([#474](https://github.com/Shir0o/bnpb/issues/474)) ([1486360](https://github.com/Shir0o/bnpb/commit/1486360ae525e3466f472c6cd8d7186824b82b0c))


### Bug Fixes

* **privacy:** redact error details and fix MCP write warning ([#472](https://github.com/Shir0o/bnpb/issues/472)) ([be74f2e](https://github.com/Shir0o/bnpb/commit/be74f2e91da62ed3b9667ff0c8aa7bdc884e21cc))

## [1.34.0](https://github.com/Shir0o/bnpb/compare/v1.33.1...v1.34.0) (2026-12-25)


### Features

* **privacy:** gate sync on encryption, narrow Drive scopes, optional remote purge ([#469](https://github.com/Shir0o/bnpb/issues/469)) ([cef9c33](https://github.com/Shir0o/bnpb/commit/cef9c339905e1682246351f16f87b803de70153d))

## [1.33.1](https://github.com/Shir0o/bnpb/compare/v1.33.0...v1.33.1) (2026-12-25)


### Bug Fixes

* **privacy:** harden MCP consent framing, redact SQL errors, clarify purge ([#467](https://github.com/Shir0o/bnpb/issues/467)) ([7db5bb5](https://github.com/Shir0o/bnpb/commit/7db5bb51cc0b260fbb42692a6c834bca3f8f93f7))

## [1.33.0](https://github.com/Shir0o/bnpb/compare/v1.32.0...v1.33.0) (2026-12-25)


### Features

* **timetracking:** stop guessing names and redesign the review sheet ([#464](https://github.com/Shir0o/bnpb/issues/464)) ([cd64f3b](https://github.com/Shir0o/bnpb/commit/cd64f3bb263a02dfb3eaad06087aadc130c99201))

## [1.32.0](https://github.com/Shir0o/bnpb/compare/v1.31.0...v1.32.0) (2026-12-24)


### Features

* **ui:** polish main screens ([#462](https://github.com/Shir0o/bnpb/issues/462)) ([6f0be6f](https://github.com/Shir0o/bnpb/commit/6f0be6f7723db97acc9978e9a8259ebb31ee9a5d))

## [1.31.0](https://github.com/Shir0o/bnpb/compare/v1.30.1...v1.31.0) (2026-12-24)


### Features

* remove unused features ([#460](https://github.com/Shir0o/bnpb/issues/460)) ([d967f9e](https://github.com/Shir0o/bnpb/commit/d967f9e388ba91a6b89d2c5e8ecb0623fbc0905b))

## [1.30.1](https://github.com/Shir0o/bnpb/compare/v1.30.0...v1.30.1) (2026-12-24)


### Bug Fixes

* **ui:** wrap contact detail stage chips to prevent clipping ([#458](https://github.com/Shir0o/bnpb/issues/458)) ([c09d476](https://github.com/Shir0o/bnpb/commit/c09d4768c4ec1b4e2da4aba09ab597f9afb67e18))

## [1.30.0](https://github.com/Shir0o/bnpb/compare/v1.29.5...v1.30.0) (2026-12-23)


### Features

* **contacts:** review and bulk delete name-only contacts ([#455](https://github.com/Shir0o/bnpb/issues/455)) ([513736b](https://github.com/Shir0o/bnpb/commit/513736b014f71cd9cd451ff1cb61cb959ccf5498))
* **mcp:** add an optional AI connector ([#457](https://github.com/Shir0o/bnpb/issues/457)) ([6f69169](https://github.com/Shir0o/bnpb/commit/6f69169add6cfa4196b1519646c36cf1c8fb06e7))


### Bug Fixes

* **ui:** keep the top app bar pinned while scrolling ([#454](https://github.com/Shir0o/bnpb/issues/454)) ([6bee819](https://github.com/Shir0o/bnpb/commit/6bee8192a16aeaf4129c6482d81c6f79975ae98f))

## [1.29.5](https://github.com/Shir0o/bnpb/compare/v1.29.4...v1.29.5) (2026-12-23)


### Bug Fixes

* **ui:** equalize analytics headline metric tile heights ([#452](https://github.com/Shir0o/bnpb/issues/452)) ([ffd0a6d](https://github.com/Shir0o/bnpb/commit/ffd0a6dc8ac0e6e3efc09c3b9d2c95fb5907a9bb))

## [1.29.4](https://github.com/Shir0o/bnpb/compare/v1.29.3...v1.29.4) (2026-12-22)


### Bug Fixes

* **privacy:** scope selected-contact exports and document backup behavior (closes [#447](https://github.com/Shir0o/bnpb/issues/447)) ([#450](https://github.com/Shir0o/bnpb/issues/450)) ([eb18346](https://github.com/Shir0o/bnpb/commit/eb18346eaebfee2e005dc45a1aa0c5c33efb7b25))

## [1.29.3](https://github.com/Shir0o/bnpb/compare/v1.29.2...v1.29.3) (2026-12-22)


### Bug Fixes

* **privacy:** hide reminder previews and sync HTML policy ([#448](https://github.com/Shir0o/bnpb/issues/448)) ([fa52a9a](https://github.com/Shir0o/bnpb/commit/fa52a9a084f85ab43ae1ad891bc1c38bd43023b1))

## [1.29.2](https://github.com/Shir0o/bnpb/compare/v1.29.1...v1.29.2) (2026-12-20)


### Bug Fixes

* **ui:** wrap prayer diary filter chips across viewports ([#443](https://github.com/Shir0o/bnpb/issues/443)) ([004d62c](https://github.com/Shir0o/bnpb/commit/004d62c6d043dd0960d5ec8b32f8cf40a431ffb3))

## [1.29.1](https://github.com/Shir0o/bnpb/compare/v1.29.0...v1.29.1) (2026-12-19)


### Bug Fixes

* **interactions:** save follow-up Log prefill as a new interaction ([#436](https://github.com/Shir0o/bnpb/issues/436)) ([9029ef4](https://github.com/Shir0o/bnpb/commit/9029ef4f8d102a3d699324c29c162dc002a71f5a))

## [1.29.0](https://github.com/Shir0o/bnpb/compare/v1.28.0...v1.29.0) (2026-12-19)


### Features

* improve time-tracking review and quick interaction logging ([#437](https://github.com/Shir0o/bnpb/issues/437)) ([ca8dcb7](https://github.com/Shir0o/bnpb/commit/ca8dcb7acc2f616d1322cad2808d190c5c355ce8))

## [1.28.0](https://github.com/Shir0o/bnpb/compare/v1.27.3...v1.28.0) (2026-12-19)


### Features

* pray and diary tabs with a per-person prayed button ([#438](https://github.com/Shir0o/bnpb/issues/438)) ([a460d18](https://github.com/Shir0o/bnpb/commit/a460d18c748fe494214a46e2308d475bfa3f68f2))

## [1.27.3](https://github.com/Shir0o/bnpb/compare/v1.27.2...v1.27.3) (2026-12-19)


### Bug Fixes

* **privacy:** align contact deletion disclosure and harden .db_key fallback (closes [#433](https://github.com/Shir0o/bnpb/issues/433)) ([#434](https://github.com/Shir0o/bnpb/issues/434)) ([16e445a](https://github.com/Shir0o/bnpb/commit/16e445acb32b1d7bc31297f2e0e52b9680dfb2da))

## [1.27.2](https://github.com/Shir0o/bnpb/compare/v1.27.1...v1.27.2) (2026-12-17)


### Bug Fixes

* **privacy:** encrypt metadata, purge temp files, harden export and passcode crypto ([#421](https://github.com/Shir0o/bnpb/issues/421)) ([#431](https://github.com/Shir0o/bnpb/issues/431)) ([16b1433](https://github.com/Shir0o/bnpb/commit/16b1433b90d5c1c311de16c87e978f97e90d267b))

## [1.27.1](https://github.com/Shir0o/bnpb/compare/v1.27.0...v1.27.1) (2026-12-17)


### Bug Fixes

* **sync:** bind later-files check to local key time ([#430](https://github.com/Shir0o/bnpb/issues/430)) ([5a63b0e](https://github.com/Shir0o/bnpb/commit/5a63b0e2b7dbc47365d8634ba01fab914721da13)), closes [#428](https://github.com/Shir0o/bnpb/issues/428)
* **sync:** finish second-review fixes for sync encryption migration ([#427](https://github.com/Shir0o/bnpb/issues/427)) ([b473c85](https://github.com/Shir0o/bnpb/commit/b473c851e1bd42ac016496136a50cbc126d481a4)), closes [#412](https://github.com/Shir0o/bnpb/issues/412)

## [1.27.0](https://github.com/Shir0o/bnpb/compare/v1.26.0...v1.27.0) (2026-12-16)


### Features

* **sync:** add format-v2 sync encryption with a wrapped sync key ([#419](https://github.com/Shir0o/bnpb/issues/419)) ([1daee01](https://github.com/Shir0o/bnpb/commit/1daee01e0590677792137fd728840896e30a5e4c))
* **sync:** migrate sync files and add sync encryption settings ([#420](https://github.com/Shir0o/bnpb/issues/420)) ([294afda](https://github.com/Shir0o/bnpb/commit/294afda533378a0965243d4497fcb2cffc895941))

## [1.26.0](https://github.com/Shir0o/bnpb/compare/v1.25.0...v1.26.0) (2026-12-16)


### Features

* **prayer-diary:** edit the note on an answered prayer ([#422](https://github.com/Shir0o/bnpb/issues/422)) ([61ef4ef](https://github.com/Shir0o/bnpb/commit/61ef4efab16262d490bff4b0b1bf5f0d3d3c8b65))


### Bug Fixes

* **timetracking:** leave shared first names unmatched ([#423](https://github.com/Shir0o/bnpb/issues/423)) ([92c1c13](https://github.com/Shir0o/bnpb/commit/92c1c13119291d9096c183c8b4635c08977522eb))

## [1.25.0](https://github.com/Shir0o/bnpb/compare/v1.24.2...v1.25.0) (2026-12-15)


### Features

* **sync:** encrypt delta files with a shared sync passphrase ([#416](https://github.com/Shir0o/bnpb/issues/416)) ([5de7b8f](https://github.com/Shir0o/bnpb/commit/5de7b8f3e85f143c29150854e8870bfd9616d8c0))

## [1.24.2](https://github.com/Shir0o/bnpb/compare/v1.24.1...v1.24.2) (2026-12-15)


### Bug Fixes

* **privacy:** bundle PlusJakartaSans fonts, hash cursors, harden wipe ([#413](https://github.com/Shir0o/bnpb/issues/413)) ([0de650d](https://github.com/Shir0o/bnpb/commit/0de650dc5522af73d5c0cb0f0c3458829437e02a))

## [1.24.1](https://github.com/Shir0o/bnpb/compare/v1.24.0...v1.24.1) (2026-12-11)


### Bug Fixes

* **prayer-diary:** clarify the prayer action and simplify cards ([#406](https://github.com/Shir0o/bnpb/issues/406)) ([29e94cb](https://github.com/Shir0o/bnpb/commit/29e94cbf1988abe8c22785e794048939a8a776da))
* **ui:** keep sync segments single-line on narrow viewports ([#408](https://github.com/Shir0o/bnpb/issues/408)) ([f7292c3](https://github.com/Shir0o/bnpb/commit/f7292c3b34d1978ff4759db89098d975ae67be10))

## [1.24.0](https://github.com/Shir0o/bnpb/compare/v1.23.1...v1.24.0) (2026-12-09)


### Features

* **mcp:** add batch stage_candidate_resolutions tool ([#405](https://github.com/Shir0o/bnpb/issues/405)) ([f63e09d](https://github.com/Shir0o/bnpb/commit/f63e09d8fc689c9a1abe4ab2fc2eb1b21df7cee2))


### Bug Fixes

* **time-tracking:** resend only the open review queue ([#403](https://github.com/Shir0o/bnpb/issues/403)) ([76ee686](https://github.com/Shir0o/bnpb/commit/76ee686d39b9e0a23b4b12575e4dcd8f01a5501c))

## [1.23.1](https://github.com/Shir0o/bnpb/compare/v1.23.0...v1.23.1) (2026-12-06)


### Bug Fixes

* **time-tracker:** prevent double import while commit runs ([#400](https://github.com/Shir0o/bnpb/issues/400)) ([9c20130](https://github.com/Shir0o/bnpb/commit/9c2013020b0584a230b2b1dbe0baa4e4711cf64e))

## [1.23.0](https://github.com/Shir0o/bnpb/compare/v1.22.1...v1.23.0) (2026-12-05)


### Features

* **mcp:** add contact edit, delete, locations and restore tools ([#397](https://github.com/Shir0o/bnpb/issues/397)) ([19b903c](https://github.com/Shir0o/bnpb/commit/19b903c15e8401c43a20fb2cd97fd8e2396b8fa1))

## [1.22.1](https://github.com/Shir0o/bnpb/compare/v1.22.0...v1.22.1) (2026-12-05)


### Bug Fixes

* **ui:** make export options sheet responsive at small sizes ([#395](https://github.com/Shir0o/bnpb/issues/395)) ([d50362f](https://github.com/Shir0o/bnpb/commit/d50362fad02465cbae0bb8c15ca969e37720075b))

## [1.22.0](https://github.com/Shir0o/bnpb/compare/v1.21.1...v1.22.0) (2026-12-05)


### Features

* **mcp:** add create_contact tool for name-only contacts ([#393](https://github.com/Shir0o/bnpb/issues/393)) ([33aac9c](https://github.com/Shir0o/bnpb/commit/33aac9cacc9db300174edf3c6204c41cfde3af2a))

## [1.21.1](https://github.com/Shir0o/bnpb/compare/v1.21.0...v1.21.1) (2026-12-05)


### Bug Fixes

* **settings:** keep the title and generalize time tracking copy ([#389](https://github.com/Shir0o/bnpb/issues/389)) ([9ac7c80](https://github.com/Shir0o/bnpb/commit/9ac7c800940753a90b0e92d37862bfa2cb874d1e))

## [1.21.0](https://github.com/Shir0o/bnpb/compare/v1.20.1...v1.21.0) (2026-12-05)


### Features

* **time-tracker:** add resend review queue action on phone ([#388](https://github.com/Shir0o/bnpb/issues/388)) ([90fb011](https://github.com/Shir0o/bnpb/commit/90fb0112ab7a3fb149caf68854fd043c492ca1c0))

## [1.20.1](https://github.com/Shir0o/bnpb/compare/v1.20.0...v1.20.1) (2026-12-04)


### Bug Fixes

* **sync:** remove CISA tracker push ([#386](https://github.com/Shir0o/bnpb/issues/386)) ([9c78241](https://github.com/Shir0o/bnpb/commit/9c78241bc404abf0bfdd45541139e9ad4d7f0c85))

## [1.20.0](https://github.com/Shir0o/bnpb/compare/v1.19.3...v1.20.0) (2026-12-04)


### Features

* **mcp:** add dismiss_candidates tool for the review queue ([#384](https://github.com/Shir0o/bnpb/issues/384)) ([33d952a](https://github.com/Shir0o/bnpb/commit/33d952af9d4b2b1f25704f9fb1483b85e6a67642))

## [1.19.3](https://github.com/Shir0o/bnpb/compare/v1.19.2...v1.19.3) (2026-12-04)


### Bug Fixes

* **macos:** remove illegal double hyphen from entitlements comment ([#382](https://github.com/Shir0o/bnpb/issues/382)) ([9e4b8f9](https://github.com/Shir0o/bnpb/commit/9e4b8f98f39f85b110ae750df4cc78314a2cc262))

## [1.19.2](https://github.com/Shir0o/bnpb/compare/v1.19.1...v1.19.2) (2026-12-04)


### Bug Fixes

* **macos:** build release app unsigned then sign in CI ([#380](https://github.com/Shir0o/bnpb/issues/380)) ([998ee66](https://github.com/Shir0o/bnpb/commit/998ee6634424435c12210e8c76ab22fa22ae0048))

## [1.19.1](https://github.com/Shir0o/bnpb/compare/v1.19.0...v1.19.1) (2026-12-04)


### Bug Fixes

* **macos:** embed provisioning profile for Google Sign-In keychain ([#378](https://github.com/Shir0o/bnpb/issues/378)) ([dd17f21](https://github.com/Shir0o/bnpb/commit/dd17f217975fd5d31dcdf01e02b8542e42877cc8))

## [1.19.0](https://github.com/Shir0o/bnpb/compare/v1.18.1...v1.19.0) (2026-12-03)


### Features

* **macos:** enable Sparkle 2 updates and fix timezone startup crash ([#376](https://github.com/Shir0o/bnpb/issues/376)) ([b4751c2](https://github.com/Shir0o/bnpb/commit/b4751c2d0d5f4ec52a9d4863f185f296387f49fd))

## [1.18.1](https://github.com/Shir0o/bnpb/compare/v1.18.0...v1.18.1) (2026-12-03)


### Bug Fixes

* **macos:** sign and notarize release builds with Developer ID ([#374](https://github.com/Shir0o/bnpb/issues/374)) ([9bce98c](https://github.com/Shir0o/bnpb/commit/9bce98ccdeff484ccb18bf5b17da73326f989c34))

## [1.18.0](https://github.com/Shir0o/bnpb/compare/v1.17.0...v1.18.0) (2026-12-03)


### Features

* allow prayer requests without a contact ([#372](https://github.com/Shir0o/bnpb/issues/372)) ([5ce2db1](https://github.com/Shir0o/bnpb/commit/5ce2db13c5426d94ceae2bab1a792cfc1dd10299))

## [1.17.0](https://github.com/Shir0o/bnpb/compare/v1.16.0...v1.17.0) (2026-12-03)


### Features

* remove in-app AI and keep the local MCP boundary ([#370](https://github.com/Shir0o/bnpb/issues/370)) ([cd2d2a4](https://github.com/Shir0o/bnpb/commit/cd2d2a43238d75d47be2a91ab7f6ebb255a86a93))

## [1.16.0](https://github.com/Shir0o/bnpb/compare/v1.15.0...v1.16.0) (2026-12-03)


### Features

* local MCP server for Tempo queue review ([#368](https://github.com/Shir0o/bnpb/issues/368)) ([139d4e7](https://github.com/Shir0o/bnpb/commit/139d4e7bfe0b3d75dba94c094facf9c38dc05861))

## [1.15.0](https://github.com/Shir0o/bnpb/compare/v1.14.2...v1.15.0) (2026-12-03)


### Features

* sync Tempo review queue across devices ([#366](https://github.com/Shir0o/bnpb/issues/366)) ([f10009b](https://github.com/Shir0o/bnpb/commit/f10009b34e65cb16c3bb599ece08a20b351738a4))

## [1.14.2](https://github.com/Shir0o/bnpb/compare/v1.14.1...v1.14.2) (2026-12-01)


### Bug Fixes

* **sync:** link all names after dashes, rerun backfill, refresh queue ([#363](https://github.com/Shir0o/bnpb/issues/363)) ([f347833](https://github.com/Shir0o/bnpb/commit/f3478338be44305b93c6be79a925670a3c1679ee))

## [1.14.1](https://github.com/Shir0o/bnpb/compare/v1.14.0...v1.14.1) (2026-11-29)


### Bug Fixes

* **ui:** expand UI audit coverage and fix chip wrap and a11y issues ([#359](https://github.com/Shir0o/bnpb/issues/359)) ([72988d1](https://github.com/Shir0o/bnpb/commit/72988d10ce7d0566a5b0132db0a1b2344874e50e))

## [1.14.0](https://github.com/Shir0o/bnpb/compare/v1.13.3...v1.14.0) (2026-11-21)


### Features

* read Tempo's export name and every same-named Time track folder ([#355](https://github.com/Shir0o/bnpb/issues/355)) ([74c5dd9](https://github.com/Shir0o/bnpb/commit/74c5dd9548becd29e9283a823ff1a0b732cdc577))


### Bug Fixes

* **ui:** align stage chips and fix narrow-screen overflows ([#357](https://github.com/Shir0o/bnpb/issues/357)) ([217ce02](https://github.com/Shir0o/bnpb/commit/217ce02b7608899e7f68b9254b5767e5af7c56fb))

## [1.13.3](https://github.com/Shir0o/bnpb/compare/v1.13.2...v1.13.3) (2026-11-14)


### Bug Fixes

* **ui:** improve navigation bar scaling and accessibility contrast ([#351](https://github.com/Shir0o/bnpb/issues/351)) ([2369c17](https://github.com/Shir0o/bnpb/commit/2369c178efb4712c3b124c859cc79304fec12d5f))

## [1.13.2](https://github.com/Shir0o/bnpb/compare/v1.13.1...v1.13.2) (2026-11-11)


### Bug Fixes

* **ui:** top-align alert card indicators and add button semantics ([#349](https://github.com/Shir0o/bnpb/issues/349)) ([2fe8f0f](https://github.com/Shir0o/bnpb/commit/2fe8f0f4c09c26540029cc2d44bd56b0e5347c1c))

## [1.13.1](https://github.com/Shir0o/bnpb/compare/v1.13.0...v1.13.1) (2026-11-10)


### Bug Fixes

* **ui:** fix small viewport overflow and tap target sizing ([#347](https://github.com/Shir0o/bnpb/issues/347)) ([d864980](https://github.com/Shir0o/bnpb/commit/d864980ea8f5806a5afa5288bcc4050ac55f5284))

## [1.13.0](https://github.com/Shir0o/bnpb/compare/v1.12.1...v1.13.0) (2026-11-06)


### Features

* **ai:** add manual Re-index button to Ask ([#329](https://github.com/Shir0o/bnpb/issues/329)) ([67edea5](https://github.com/Shir0o/bnpb/commit/67edea5e2ce002135088270380b211690d0bfcf9)), closes [#177](https://github.com/Shir0o/bnpb/issues/177)
* **prayer:** redesign diary, list, and request flows with quick actions ([#340](https://github.com/Shir0o/bnpb/issues/340)) ([62ad441](https://github.com/Shir0o/bnpb/commit/62ad441643d66b9398d2e794559f547e6532e0f6))
* **settings:** gate the macOS CISA card ([#342](https://github.com/Shir0o/bnpb/issues/342)) ([#343](https://github.com/Shir0o/bnpb/issues/343)) ([f0ee3b9](https://github.com/Shir0o/bnpb/commit/f0ee3b917e205f17e8832947bd734d7d60a1480d))
* **settings:** hide the CISA integration behind a version tap ([#341](https://github.com/Shir0o/bnpb/issues/341)) ([23c352a](https://github.com/Shir0o/bnpb/commit/23c352aef983da7cbef66cb4b0e6d43be1655e90))


### Bug Fixes

* **ci:** set explicit read permissions on workflow (alert [#1](https://github.com/Shir0o/bnpb/issues/1)) ([#337](https://github.com/Shir0o/bnpb/issues/337)) ([b996425](https://github.com/Shir0o/bnpb/commit/b9964253978245c3aa8c650ff9558917661f1180))

## [1.12.1](https://github.com/Shir0o/bnpb/compare/v1.12.0...v1.12.1) (2026-10-16)


### Bug Fixes

* **macos:** add keychain entitlement and client ID for Google Sign-In ([#326](https://github.com/Shir0o/bnpb/issues/326)) ([50f9e57](https://github.com/Shir0o/bnpb/commit/50f9e57330f4686e57bc919fd526a68524981846))

## [1.12.0](https://github.com/Shir0o/bnpb/compare/v1.11.0...v1.12.0) (2026-10-15)


### Features

* **desktop:** release macOS app via GitHub Actions CI ([#323](https://github.com/Shir0o/bnpb/issues/323)) ([54b99c4](https://github.com/Shir0o/bnpb/commit/54b99c4d218398b2deaa84f494c9692fcc5fd545))

## [1.11.0](https://github.com/Shir0o/bnpb/compare/v1.10.1...v1.11.0) (2026-10-15)


### Features

* **desktop:** init desktop version with design system and audit remediations ([#320](https://github.com/Shir0o/bnpb/issues/320)) ([8f3324b](https://github.com/Shir0o/bnpb/commit/8f3324b03eea83c46a5ef3590aa02bb63e425ef6))
* **sync:** live Google Drive sync while the app is in the foreground ([#317](https://github.com/Shir0o/bnpb/issues/317)) ([#319](https://github.com/Shir0o/bnpb/issues/319)) ([b4e5909](https://github.com/Shir0o/bnpb/commit/b4e59092897de81dc7632721d4053ab47aeade4d))


### Bug Fixes

* **sync:** compare contact and prayer request updatedAt as instants ([#313](https://github.com/Shir0o/bnpb/issues/313)) ([#318](https://github.com/Shir0o/bnpb/issues/318)) ([9189ea0](https://github.com/Shir0o/bnpb/commit/9189ea050508250166636e0a067d0b4c58ab4718))

## [1.10.1](https://github.com/Shir0o/bnpb/compare/v1.10.0...v1.10.1) (2026-10-13)


### Bug Fixes

* **sync:** keep all names from Time Tracker comments and backfill imports ([#314](https://github.com/Shir0o/bnpb/issues/314)) ([c453ebf](https://github.com/Shir0o/bnpb/commit/c453ebffa4f72eda602a4a37acf92ea9d38ce233))
* **sync:** review fixes for the CISA Tracker push ([#311](https://github.com/Shir0o/bnpb/issues/311)) ([c8c8f23](https://github.com/Shir0o/bnpb/commit/c8c8f2300e620b33a23d901584e7c38fb2445905))

## [1.10.0](https://github.com/Shir0o/bnpb/compare/v1.9.0...v1.10.0) (2026-10-09)


### Features

* **sync:** push interactions to CISA Tracker ([#309](https://github.com/Shir0o/bnpb/issues/309)) ([#310](https://github.com/Shir0o/bnpb/issues/310)) ([df2cc1c](https://github.com/Shir0o/bnpb/commit/df2cc1c0e40e29495bd15e0de492620d021a8779))


### Bug Fixes

* **ci:** format Play Store release notes without leading spaces or excess blank lines ([#306](https://github.com/Shir0o/bnpb/issues/306)) ([344ac06](https://github.com/Shir0o/bnpb/commit/344ac064d63311e12c8280dec761bbc8d416ad99))

## [1.9.0](https://github.com/Shir0o/bnpb/compare/v1.8.0...v1.9.0) (2026-09-25)


### Features

* **sync:** persistent dismissal of Time Tracker staging candidates ([#301](https://github.com/Shir0o/bnpb/issues/301)) ([e260fcd](https://github.com/Shir0o/bnpb/commit/e260fcd90a09ef7df57336e6bb1149d71ecbc1b8))


### Bug Fixes

* **reminders:** stop recurring rescheduling of overdue prayer requests and interactions ([#299](https://github.com/Shir0o/bnpb/issues/299)) ([47cae8b](https://github.com/Shir0o/bnpb/commit/47cae8bbf2d54c4f6f1d06f54289cd79c5f5ed27)), closes [#287](https://github.com/Shir0o/bnpb/issues/287)

## [1.8.0](https://github.com/Shir0o/bnpb/compare/v1.7.0...v1.8.0) (2026-09-19)


### Features

* improve staging queue, quick contact create, and AI resolver reliability ([#296](https://github.com/Shir0o/bnpb/issues/296)) ([bcf2201](https://github.com/Shir0o/bnpb/commit/bcf2201e7c3fa25dda8f8e1e259e139ecb232d9e))


### Bug Fixes

* **ai:** remove hf cloud, dynamic cloud disclosure, accurate gemini rates, and on-device model selector ([#295](https://github.com/Shir0o/bnpb/issues/295)) ([b8436e8](https://github.com/Shir0o/bnpb/commit/b8436e8f3c4cc4722dcb1fcee4e69a3c23066bc8))

## [1.7.0](https://github.com/Shir0o/bnpb/compare/v1.6.0...v1.7.0) (2026-09-19)


### Features

* **sync:** tokenized attendance parsing, collision triage, multi-select, and dynamic multi-provider AI ([#291](https://github.com/Shir0o/bnpb/issues/291)) ([#292](https://github.com/Shir0o/bnpb/issues/292)) ([39bfa4f](https://github.com/Shir0o/bnpb/commit/39bfa4f69f716915e6cb8d4feaa612629565b002))

## [1.6.0](https://github.com/Shir0o/bnpb/compare/v1.5.0...v1.6.0) (2026-09-18)


### Features

* **sync:** configurable contact name markers and staging triage ([#288](https://github.com/Shir0o/bnpb/issues/288)) ([b90ed5f](https://github.com/Shir0o/bnpb/commit/b90ed5f169e3accf52fea3d769db63b7bb558311))

## [1.5.0](https://github.com/Shir0o/bnpb/compare/v1.4.0...v1.5.0) (2026-09-18)


### Features

* **recurring:** shared patterns with per-occurrence attendance and editable defaults ([#283](https://github.com/Shir0o/bnpb/issues/283)) ([e02b090](https://github.com/Shir0o/bnpb/commit/e02b090d3196812e68068cf2229752340845e2c6))
* **sync:** configurable Google Drive folder, incremental scope authorization, and resilient UI error handling ([#285](https://github.com/Shir0o/bnpb/issues/285)) ([#286](https://github.com/Shir0o/bnpb/issues/286)) ([3b36877](https://github.com/Shir0o/bnpb/commit/3b3687708c6d6e64bc46c2e4666ffaf024410067))

## [1.4.0](https://github.com/Shir0o/bnpb/compare/v1.3.0...v1.4.0) (2026-09-16)


### Features

* **sync:** automate Simple Time Tracker CSV sync via Google Drive with Staging Queue ([#277](https://github.com/Shir0o/bnpb/issues/277)) ([#278](https://github.com/Shir0o/bnpb/issues/278)) ([c733898](https://github.com/Shir0o/bnpb/commit/c733898e2cd5ed4baea3329adc4b39799973c339))

## [1.3.0](https://github.com/Shir0o/bnpb/compare/v1.2.1...v1.3.0) (2026-09-14)


### Features

* infer recurring log patterns and suggest next entries ([#267](https://github.com/Shir0o/bnpb/issues/267)) ([6bd6904](https://github.com/Shir0o/bnpb/commit/6bd6904ad4bf3c95d144204960bbdc3e98b86cb3))


### Bug Fixes

* persist contact stage and add explicit prayer diary status actions ([#269](https://github.com/Shir0o/bnpb/issues/269)) ([e8eb7c1](https://github.com/Shir0o/bnpb/commit/e8eb7c13c374edcd19584aff32e674c4e505c035))

## [1.2.1](https://github.com/Shir0o/bnpb/compare/v1.2.0...v1.2.1) (2026-09-09)


### Bug Fixes

* reconcile prayer list sync across devices and fix json export import ([#264](https://github.com/Shir0o/bnpb/issues/264)) ([5c01af6](https://github.com/Shir0o/bnpb/commit/5c01af6a77d40707cfd43861bbb08b1088764dcc))

## [1.2.0](https://github.com/Shir0o/bnpb/compare/v1.1.0...v1.2.0) (2026-09-07)


### Features

* add clear button to home page search bar ([84b8019](https://github.com/Shir0o/bnpb/commit/84b80198b1b031b9d4cb1c4e4ce5d15ddf3d0fbc))
* Add inline contact creation within selection sheet on prayer list page ([#221](https://github.com/Shir0o/bnpb/issues/221)) ([5af6347](https://github.com/Shir0o/bnpb/commit/5af6347cb218f726a6bf846fd5a37e6820820938))
* add interaction de-duplication in settings ([#212](https://github.com/Shir0o/bnpb/issues/212)) ([0325318](https://github.com/Shir0o/bnpb/commit/0325318ef4c23d36b776358f8be43cc6417d35c1))
* add macOS contacts grid view ([a111d10](https://github.com/Shir0o/bnpb/commit/a111d104fe6923acaba6828b46eb004cdbdb8eb0))
* Add notes to contact, update DB schema (v13), and enhance export/import ([b17bb13](https://github.com/Shir0o/bnpb/commit/b17bb131774e8ebef1e9a844c98a6ad65e3b6fc6))
* add RepaintBoundary to PeopleCard for performance ([5c32af0](https://github.com/Shir0o/bnpb/commit/5c32af047d97e089e3d2110305375f0bc8f6d9b9))
* add stage confirm system and period review ([#248](https://github.com/Shir0o/bnpb/issues/248)) ([78eb72e](https://github.com/Shir0o/bnpb/commit/78eb72e6fb97df305b5365ba68b35ae2e6c0f9b7))
* Add suggested contacts with ranking and animation ([42714c7](https://github.com/Shir0o/bnpb/commit/42714c784352ddc9afa9f1e76ca483ebc45b4940))
* **android:** add release signing configuration with debug fallback ([66dd172](https://github.com/Shir0o/bnpb/commit/66dd172c04e7fb236255b8f5ecd9d336a3b0072f))
* **assets:** add new app icons for all platforms ([f1dd1d2](https://github.com/Shir0o/bnpb/commit/f1dd1d2d7e0b70d12d4b82b1fbc5f17b11c7c709))
* Auto dial-back interaction start time based on duration input ([2e834ac](https://github.com/Shir0o/bnpb/commit/2e834ace19df9c6de6e57cc753ef1933d8ee6505))
* Auto dial-back interaction start time based on duration input ([18f3d5b](https://github.com/Shir0o/bnpb/commit/18f3d5b6c41661155626436595f0caf5d747a995))
* auto-dismiss prayer list snackbar on pop/navigation and add AI suggestions setting ([#214](https://github.com/Shir0o/bnpb/issues/214)) ([be66635](https://github.com/Shir0o/bnpb/commit/be666355af55f3cf20c4d84b3f95e7e5991baee5))
* **db:** add clearAllData maintenance method to DBHelper ([8182617](https://github.com/Shir0o/bnpb/commit/81826175c109dddc0a3e989b9bdaa9cd049ad96b))
* disable app bar scroll overlay globally, customize font size in settings, scale up title fonts, and resize header buttons ([#232](https://github.com/Shir0o/bnpb/issues/232)) ([a46f903](https://github.com/Shir0o/bnpb/commit/a46f90310a47dd8e62af136928db438e7f22eab9))
* **docs,db,sync:** refactor database layer to DAOs, finalize sync, and add project documentation ([8dab1a8](https://github.com/Shir0o/bnpb/commit/8dab1a8d97203ec44f38fc842a8f1fe65d16251c))
* Enable Cmd+R refresh on macOS, fix sync bugs ([69d03bd](https://github.com/Shir0o/bnpb/commit/69d03bd58b83054f86b006ad8a77b9d953612fc4))
* enhance export UI with animations and fix spacing ([ba67f5b](https://github.com/Shir0o/bnpb/commit/ba67f5b7cb70c0dcbca81c904d2b5fa234c9a8e1))
* gate exact alarm permission behind opt-in ([a52128a](https://github.com/Shir0o/bnpb/commit/a52128ad64cdb8dbf7486496f9de05c6c7ff9270))
* hide top bar on scroll down across all pages ([#234](https://github.com/Shir0o/bnpb/issues/234)) ([0c36112](https://github.com/Shir0o/bnpb/commit/0c36112f03a3c463270f19aac6dce3b4358567e0))
* implement custom settings switch toggles for crisp utility design ([#237](https://github.com/Shir0o/bnpb/issues/237)) ([9d8c3d3](https://github.com/Shir0o/bnpb/commit/9d8c3d318b56c5921391d70ad1918ea475c9baef))
* implement dark mode, group count badges, and gesture-based multi-select ([#236](https://github.com/Shir0o/bnpb/issues/236)) ([1405e3d](https://github.com/Shir0o/bnpb/commit/1405e3d0b422ada3f5337aa2856b53a44a38da2f))
* Implement data synchronization logic with a new SyncCoordinator service for managing data export, import, and merging. ([bec0ed4](https://github.com/Shir0o/bnpb/commit/bec0ed4844ba28c9ecdbb4954662ddeec4313b92))
* implement Google Drive sync, force light theme on MacOS, and fix settings scroll jump ([35a7249](https://github.com/Shir0o/bnpb/commit/35a724915e8a5d39ea6a9c311b9c14a19f8261c6))
* Implement interaction de-duplication dry run & preview confirmation dialog ([#215](https://github.com/Shir0o/bnpb/issues/215)) ([08507a6](https://github.com/Shir0o/bnpb/commit/08507a6d75e8e2b927c2a293e6b8f32720fd652a))
* implement macOS contact details design ([a8582fe](https://github.com/Shir0o/bnpb/commit/a8582fe32d596dcfad7c76d9e20530e5bba16873))
* implement Ready to log interaction suggestion card from BNPB Prototype ([#247](https://github.com/Shir0o/bnpb/issues/247)) ([d34ecd5](https://github.com/Shir0o/bnpb/commit/d34ecd5b309ba2a9d0b6c8a92cfc52631ff36f55))
* Implement safe sync on app open/close with integrity checks ([c551316](https://github.com/Shir0o/bnpb/commit/c5513168402a43e18ff6683d7fd00c5da77ca415))
* implement scroll anchoring, bulk select location editing, and detailed deduplication dry run comparison ([#235](https://github.com/Shir0o/bnpb/issues/235)) ([eca246e](https://github.com/Shir0o/bnpb/commit/eca246e8323e7e668eb886172476788eb8eb81eb))
* improve backup/restore UX and robust Google Sign-In ([16cbd84](https://github.com/Shir0o/bnpb/commit/16cbd84f65bf5b8dabaab0e1a54c8e01384f8050))
* Improve sync/export for shared prayer requests and polish UI ([4c52e95](https://github.com/Shir0o/bnpb/commit/4c52e95ae3382242d8ee22e6021a132eaad9f597))
* integrate Gemini AI for smart suggestions with persistent caching ([47913bf](https://github.com/Shir0o/bnpb/commit/47913bfdb4cc52c75ed6007bb02702fce6201b24))
* macOS Contacts Grid View ([2d700b0](https://github.com/Shir0o/bnpb/commit/2d700b0b01ac25f0d48fb97e243ad9cf06579ee7))
* **macos:** add Select Contact button and integrate Prayer List data into Active Contacts view ([505ed58](https://github.com/Shir0o/bnpb/commit/505ed58239d1418a17980e47ed3d040c27f7b5d3))
* **macos:** implement marking prayer request as answered ([e80fdf1](https://github.com/Shir0o/bnpb/commit/e80fdf1d5ec7bbac7f45c10ee490fff04469c183))
* **macos:** implement Prayer Diary page and integrate into shell ([55f161d](https://github.com/Shir0o/bnpb/commit/55f161de4d9858db58dc02c4065996c091780cf2))
* **macos:** update Prayer Diary UI with inline editing and Stitch design ([da07941](https://github.com/Shir0o/bnpb/commit/da0794149cfce7b215bccabbe06ed82de427e427))
* **macos:** update settings UI to match Stitch design and fix Google Sign-In credentials ([9a5d54d](https://github.com/Shir0o/bnpb/commit/9a5d54d59e7a440d0df0775d912608eabdcebfd2))
* Optimize ContactSearchService._normalize RegExp compilation ([a03a053](https://github.com/Shir0o/bnpb/commit/a03a053e5ae15ba63fc635e07001c1387e665428))
* Optimize HomePage data loading and reduce rebuilds ([d1bde09](https://github.com/Shir0o/bnpb/commit/d1bde0912dba6fee179554bd4919e32909a53828))
* Optimize image memory usage in ContactDetailsPage ([434be9b](https://github.com/Shir0o/bnpb/commit/434be9b38e46fcc825ba3e235a898799aafe75be))
* Optimize memory for PeopleCard recognition photos ([ba53f1f](https://github.com/Shir0o/bnpb/commit/ba53f1f0b011e9e51614494a75d2ac07ae5f4b92))
* Optimize SmoothExpansionTile with RepaintBoundary for silky animations ([7214bd6](https://github.com/Shir0o/bnpb/commit/7214bd6f4f7c3e0797a3aba79db7223508f7a604))
* optimize sync and improve prayer list consistency ([d262bd3](https://github.com/Shir0o/bnpb/commit/d262bd346c96726fbbdb25c481e0a6a2c97f3eaa))
* optimize sync and improve prayer list consistency ([203bbc0](https://github.com/Shir0o/bnpb/commit/203bbc0cf11f6d8cc659e085167cae4e674dcc00))
* Parallelize Google Drive sync downloads and uploads ([cac3e52](https://github.com/Shir0o/bnpb/commit/cac3e52922866ab52b6bdb7045386ec4922b07d1))
* **perf:** Offload contact search to isolate ([d2dcef3](https://github.com/Shir0o/bnpb/commit/d2dcef3cc60c5ebc40fd7e598dbd94411e452eef))
* **ready-to-log:** add per-feature gate for scripture-ref AI fallback ([8cbc39f](https://github.com/Shir0o/bnpb/commit/8cbc39f122f46a1cda8d0bc58efecf5cf50e0368))
* **ready-to-log:** add per-feature toggle to AI settings ([d3a88f9](https://github.com/Shir0o/bnpb/commit/d3a88f9f76615ebc8ef1d2314b7e195689cde551))
* **ready-to-log:** add ScriptureRef.tryAdvance with expanded regex set ([8dd43b4](https://github.com/Shir0o/bnpb/commit/8dd43b47e4e2f059c2d37308f5f233268a6d4c8f))
* **ready-to-log:** add ScriptureRefAdvancementPipeline ([6a9443f](https://github.com/Shir0o/bnpb/commit/6a9443f06c824fa2658d6574a709554aaae3adfd))
* **ready-to-log:** add ScriptureRefAdvancementService ([bc4e42b](https://github.com/Shir0o/bnpb/commit/bc4e42b387e607d09e2d1ca9b3bda4c1344d3928))
* **ready-to-log:** wire home_page card to scripture-ref pipeline ([e7a87d7](https://github.com/Shir0o/bnpb/commit/e7a87d7a20673c1d85f6eb13e217bb62e844d48a))
* redesign home page suggestion card with priority badges and quick interaction logging ([#245](https://github.com/Shir0o/bnpb/issues/245)) ([f2aaaf5](https://github.com/Shir0o/bnpb/commit/f2aaaf59870756933d52c34b4ae944a1c7cc2760))
* Refine follow-up suggestion logic and add heuristics fallback ([#217](https://github.com/Shir0o/bnpb/issues/217)) ([f1c6cff](https://github.com/Shir0o/bnpb/commit/f1c6cff4d875a33d98e58be64576fe59803a70f0))
* **release:** set up automated release to google internal testing track ([#260](https://github.com/Shir0o/bnpb/issues/260)) ([7136d81](https://github.com/Shir0o/bnpb/commit/7136d811d3ba652023d9e3196fbeb110a578198c))
* replace interaction categories with notes ([778236d](https://github.com/Shir0o/bnpb/commit/778236dcf0d579f3277f185e9ac5b39481e19ebb))
* replace loading spinner with skeleton loader ([55e15e9](https://github.com/Shir0o/bnpb/commit/55e15e9580eda395db196ab7ff20b72f3a939f56))
* smooth home page animations, refined skeleton loading, and optimized closing behavior ([0c592e4](https://github.com/Shir0o/bnpb/commit/0c592e417c6d1d6bc3c6038a534b9f193951b293))
* sort prayer diary by status (pending first) and date ([bc15954](https://github.com/Shir0o/bnpb/commit/bc159541f0809e34b9259442b5f926dd05bbf7fd))
* support manual occurred time entry ([00299e3](https://github.com/Shir0o/bnpb/commit/00299e3516a71cd1a334b1ca8063cafe4203d2c2))
* support manual occurred time entry ([7c5f7e1](https://github.com/Shir0o/bnpb/commit/7c5f7e1420db8514a2279329ab584a030e619a80))
* Support multiple contacts for prayer requests and polish UI ([3523b9c](https://github.com/Shir0o/bnpb/commit/3523b9ce579e04f54636744810c0de9a27006410))
* **sync:** optimize Google Drive sign-in flow and improve sync reliability ([dd8ba3e](https://github.com/Shir0o/bnpb/commit/dd8ba3e720a729cb365febd81c25c4e1508959ed))


### Bug Fixes

* **android:** add missing notification permissions and boot receiver ([5c49c4f](https://github.com/Shir0o/bnpb/commit/5c49c4f2a89c4b33e8ea04ac9e2407bee7194ab9))
* **db:** use constant default value for prayer_lists.updatedAt migration ([7fb65b4](https://github.com/Shir0o/bnpb/commit/7fb65b46b06093ccac69eb22a116460b7d88748f))
* disable disappearing headers on prayer screens, add prayer list backup/restore & prefill quick-log ([#246](https://github.com/Shir0o/bnpb/issues/246)) ([0a850ff](https://github.com/Shir0o/bnpb/commit/0a850ff580389a48d3e20081cff889bc91263394))
* explicitly define surfaceTint in ColorSchemes to prevent fallback to green brand color ([#242](https://github.com/Shir0o/bnpb/issues/242)) ([45b9eb8](https://github.com/Shir0o/bnpb/commit/45b9eb8dd323dfbdc39a986dd1c115a698635ffe))
* improve Google Drive auth robustness and update CI docs ([baa3395](https://github.com/Shir0o/bnpb/commit/baa33953b2345918c530518ff490c1b0fe536062))
* **macos:** lazy load Google Drive API to prevent double keychain access ([feb1355](https://github.com/Shir0o/bnpb/commit/feb135590226f1638b902fe30deb6a7f5fb33309))
* **notifications:** declare ScheduledNotificationReceiver in AndroidManifest ([#253](https://github.com/Shir0o/bnpb/issues/253)) ([699b2db](https://github.com/Shir0o/bnpb/commit/699b2db04e95ff6ca0c60e524b13dac6e12ff21b))
* paginate Google Drive sync listing and harden imports against missing contacts ([#244](https://github.com/Shir0o/bnpb/issues/244)) ([02f846d](https://github.com/Shir0o/bnpb/commit/02f846d3f5bedae5f5bc8e29c3ed81710edb04f6))
* reconnect orphaned per-contact/category reminder overrides ([#241](https://github.com/Shir0o/bnpb/issues/241)) ([dfe3b5d](https://github.com/Shir0o/bnpb/commit/dfe3b5d0d88da207776afe8add5db6fafa7e3b86))
* **reminders:** fallback to inexact scheduling when exact alarm permission is missing ([8f522b4](https://github.com/Shir0o/bnpb/commit/8f522b494d4bc1aaefbf7e2ac97dbb32ba7d0910))
* resolve contact name for newly added participants in interaction sheet ([ed6d4b5](https://github.com/Shir0o/bnpb/commit/ed6d4b51d1697043dc46cdb0e5dc94ef803060e2))
* resolve contact name for newly added participants in interaction sheet ([dd31ec8](https://github.com/Shir0o/bnpb/commit/dd31ec8098dd4a8265f7dbd6243f9feacf537816))
* resolve Google Fonts crash and silence unhandled sign-in exceptions ([5390ec6](https://github.com/Shir0o/bnpb/commit/5390ec619e1cfb146c7fa3a6e53bc185895ef50f))
* resolve Google Sign-In flashes and sync hangs ([3172cbf](https://github.com/Shir0o/bnpb/commit/3172cbfcfd23d3e935e0da5d70af8f2453b0a10d))
* resolve interaction data loss and database migration error ([ea841fd](https://github.com/Shir0o/bnpb/commit/ea841fd88458ab59fc7371c0256712defb439541))
* resolve ListTile layout assertions and SQLite double-quoted literal warnings ([#216](https://github.com/Shir0o/bnpb/issues/216)) ([7a10704](https://github.com/Shir0o/bnpb/commit/7a107045460961cb404ec63f762940de8ccb7270))
* resolve sync deletion issues, prevent concurrent syncs, and improve sync stability ([c52b01e](https://github.com/Shir0o/bnpb/commit/c52b01e0c3fe56de14d8ffc1a23e282e6f3fedc5))
* **sync:** Preserve explicit timestamps on contact sync and enforce UTC across database writes ([73f1ce1](https://github.com/Shir0o/bnpb/commit/73f1ce1b23387e657a1e87b1ae968f633b50d7d8))
* **ui:** prevent modal bottom sheets from overlapping system status bar ([ba81718](https://github.com/Shir0o/bnpb/commit/ba81718231b93eeca718f9aec42d55cc6ada427d))
* update desugar_jdk_libs to 2.1.4 to fix build error ([1970d53](https://github.com/Shir0o/bnpb/commit/1970d53b91a01dc20d4120dba81698af9e0551a4))
* Update macOS deployment target to resolve build errors related to `file_picker` module. ([0cd1f46](https://github.com/Shir0o/bnpb/commit/0cd1f465c3fd896eb03a0dfd187bfe5cee11609d))


### Performance

* Add RepaintBoundary to SmoothExpansionTile ([335127b](https://github.com/Shir0o/bnpb/commit/335127b64c7dd60280faf2b22ebc33508a5fc771))
* batch fetch and merge interactions in SyncCoordinator ([#251](https://github.com/Shir0o/bnpb/issues/251)) ([3125ae8](https://github.com/Shir0o/bnpb/commit/3125ae820123ec74ae3ed65df783e7fc9061e29b))
* cache DateFormat instances to reduce build loop overhead ([91f8207](https://github.com/Shir0o/bnpb/commit/91f820799ded021cc78bc849786656a7cb8d3ef7))
* optimize contact parsing by passing objects directly ([daee619](https://github.com/Shir0o/bnpb/commit/daee6191ba8b8d363b8a270d273ac8e633ef696a))
* optimize contact search by pre-calculating trigrams ([caa3baf](https://github.com/Shir0o/bnpb/commit/caa3bafffb80caf7ebe20319b5a2de8c05170c17))
* optimize interaction orphan removal ([4d818e7](https://github.com/Shir0o/bnpb/commit/4d818e7f0728328203b9b8993fa1888b5f3e0f13))
* optimize interaction sorting and access logic ([84c37e0](https://github.com/Shir0o/bnpb/commit/84c37e0a8df22ac574246928f803221b7da68ba1))
* Optimize Log Interaction sheet open speed by reusing contacts ([eae2915](https://github.com/Shir0o/bnpb/commit/eae2915b80f91988b97d6d9d0c2b456297d0320a))
* optimize redundant list processing in Contact and Interaction models ([56f559f](https://github.com/Shir0o/bnpb/commit/56f559ff6544ac27b36e3646ab793ae47a5bf1c1))
* optimize SkeletonLoader with RepaintBoundary ([5bf7b39](https://github.com/Shir0o/bnpb/commit/5bf7b39786afce5c4ec44646b9e974c79a26e4a0))
* optimize SmoothExpansionTile build cycle ([eee597c](https://github.com/Shir0o/bnpb/commit/eee597ca90c0438f7c8ea1f70b957d32ee8cd308))
* optimize startup by moving heavy tasks to background ([b3dee45](https://github.com/Shir0o/bnpb/commit/b3dee4578a309633a4cd8a7e1c00580cc8663e1a))
* Refactor HomePage to use CustomScrollView and SliverList ([3813817](https://github.com/Shir0o/bnpb/commit/3813817f11750a19072317f7ef2ea51c0826b8eb))
* replace IntrinsicHeight with Stack in contact timeline ([2dcb166](https://github.com/Shir0o/bnpb/commit/2dcb166f4044b6e86fdaca4907c03c2290fe9352))
* replace IntrinsicHeight with Stack in contact timeline ([eca5942](https://github.com/Shir0o/bnpb/commit/eca594272b0addd6afd6837a1d0f7690210c5d15))
* **sync:** optimize Google Drive sync to only download latest files ([8261835](https://github.com/Shir0o/bnpb/commit/8261835622de6332256f8907752feda4b05cf89a))
* **ui:** optimize SettingsPage refresh logic ([56cad7e](https://github.com/Shir0o/bnpb/commit/56cad7e744807c8dd06f877df77805948c5d545a))
* use batch inserts for participant replacement in SyncCoordinator ([495b78a](https://github.com/Shir0o/bnpb/commit/495b78a345cf39a026abf20630f25647f8830e05))
* Use lazy builder in SmoothExpansionTile to reduce HomePage rebuild cost ([31d76a9](https://github.com/Shir0o/bnpb/commit/31d76a91cb47c797f442b381814cf8b398570baa))


### Refactoring

* delete unused reminder_overrides_page.dart ([4090bb3](https://github.com/Shir0o/bnpb/commit/4090bb311a3c8e23d9c466201fe5d213e435b72c))
* simplify PeopleCard by removing detailed recognition and interaction sections. ([c32ebee](https://github.com/Shir0o/bnpb/commit/c32ebeed10d46e40662648855a4d99cc5a7f51b9))

## [1.1.0] - 2026-04-28

### Added
- Google silent sign-in for improved synchronization flow.
- Filter for active follow-up reminders on the analytics page.
- Comprehensive prayer list export/import tests.
- **Intelligent Follow-up Recommendations**: AI-driven suggestions based on interaction gaps, prayer requests, and meeting notes.

### Changed
- Upgraded Google Sign-In to v7.x for enhanced security and reliability.
- Optimized performance for `buildFullExportPayload`.
- Optimized legacy interactions migration in database helper.
- Improved UI state synchronization for Google Sign-In.

### Removed
- Redundant recognition cues, tags, and specialized meeting search to simplify the UI.
- Unused backup and temporary files.
- `speech_to_text` dependency and related voice-capture UI logic.

## [1.0.0] - 2026-03-30

### Added
- Initial release of the BNPB offline-first relationship manager.
- Encrypted storage using SQLCipher and platform-secure key storage.
- Contact management with support for custom fields and interaction history.
- Relationship visualization using graph views.
- Data export in CSV, PDF, and encrypted JSON archive formats.
- Biometric and passcode lock screens.
- Prayer diary and notification scheduling.
- Analytics dashboard with relationship insights.
- Privacy policy and developer guidelines.

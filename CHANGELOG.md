# Changelog

## [0.8.0](https://github.com/ViFiLabs/protocol/compare/v0.7.0...v0.8.0) (2027-01-02)


### ⚠ BREAKING CHANGES

* ssAMMHook.metaVifi(), VARQHook.metaVifi() and VARQHook.usdc() are removed. upgradeId() gives a hook's core. vpAMMHook.metaVifi() stays, the deployment verifier reads it.
* **vault:** run vifiUSDC behind an upgradeable proxy
* **oracle:** run OracleGate and OracleZk behind upgradeable proxies
* **vpamm:** ViFiFactory takes the vpAMM beacon as a seventh constructor argument.
* **vfe:** the VARQHook constructor takes the core alone, the ViFiFactory constructor takes the VARQ beacon, DeployCurrencyHooks.run takes one start salt, and Factory__VARQHookMetaVifiMismatch and Factory__VARQHookUsdcMismatch are deprecated.
* **ssamm:** the ssAMMHook constructor takes the core alone, bindCurrency(address,bytes32) is now bindCurrency(bytes32), and the ViFiFactory constructor takes the ssAMM beacon.

* drop the hook getters that nothing in the protocol reads ([d5ca35f](https://github.com/ViFiLabs/protocol/commit/d5ca35f79f5934fb4487f8c1268f03fa959c4c67))


### Features

* **governance:** add the check-upgrade make target ([d76f148](https://github.com/ViFiLabs/protocol/commit/d76f148e26df084b91c116d4515829401218c7d1))
* **governance:** add the upgrade deploy and proposal scripts ([76428b9](https://github.com/ViFiLabs/protocol/commit/76428b944d4a4f8eb403b3ac7b715c718fe59451))
* **governance:** add the upgrade make targets ([19b2bf2](https://github.com/ViFiLabs/protocol/commit/19b2bf2f6ad23420bc62add25f8378f9d3c57b07))
* **governance:** check a planned upgrade before it is queued ([d786074](https://github.com/ViFiLabs/protocol/commit/d786074cb7043de746fe43dfa56e52a6be4cd7dc))
* **governance:** check a planned upgrade with the deployment verifier ([8e3628f](https://github.com/ViFiLabs/protocol/commit/8e3628f81cd593c907ef7fd2637963ecbba83cee))
* **governance:** deploy upgrade logic and write the Safe batches ([5fc5323](https://github.com/ViFiLabs/protocol/commit/5fc532337da230b1f4df033e187231cf640570d3))
* **oracle:** run OracleGate and OracleZk behind upgradeable proxies ([dab93dd](https://github.com/ViFiLabs/protocol/commit/dab93dd8c048bb6b2ca1c56c1727fbdbdd2ceea8))
* **oracle:** verify the oracle proxies and record their layouts ([94e0244](https://github.com/ViFiLabs/protocol/commit/94e0244f8d5a84ad9a1383a7a2774fdf42345c8a))
* **ssamm:** run each ssAMM hook as a proxy of one upgradeable beacon ([cb18644](https://github.com/ViFiLabs/protocol/commit/cb186446f1b183286955c7d09021cb1d0e819cc3))
* **vault:** run vifiUSDC behind an upgradeable proxy ([e966b5d](https://github.com/ViFiLabs/protocol/commit/e966b5d349bb898e0ba7a1dd672b04c7770076b1))
* **vault:** verify the vault proxy and record its storage layout ([7b870ac](https://github.com/ViFiLabs/protocol/commit/7b870acee464e804086c8486a3a0facd80f5e15f))
* **vfe:** run each VARQ hook as a proxy of one upgradeable beacon ([8424823](https://github.com/ViFiLabs/protocol/commit/8424823da562327e560ec44dc9e41b32d0186477))
* **vpamm:** run the vpAMM hook as a proxy of one upgradeable beacon ([ca4b953](https://github.com/ViFiLabs/protocol/commit/ca4b953d39cfa35b0bb4293411cbfa64ad406707))


### Bug Fixes

* **ayc:** guard delistAdapter against re-entry ([674a968](https://github.com/ViFiLabs/protocol/commit/674a9688d58142e6f64eff67e09ce1c2cf7e9893))
* **ayc:** guard delistAdapter against re-entry ([97d5bd2](https://github.com/ViFiLabs/protocol/commit/97d5bd253afa1efe6e283bf90be1e8aff5894308))
* check that the vpAMM beacon obeys the deployed core and its PoolManager ([4bb7d44](https://github.com/ViFiLabs/protocol/commit/4bb7d4447a0b4ce9573b2cfeca780e280d4ef9e5))
* **core:** guard the hub moves and the venue doors against re-entry ([c73ab89](https://github.com/ViFiLabs/protocol/commit/c73ab8995a40f584b1aef335dd7a95adddb75fc1))
* **core:** guard the hub moves and the venue doors against re-entry ([5a4e54e](https://github.com/ViFiLabs/protocol/commit/5a4e54e31a1a3e6a97f9c02a52234b3acb83c2b4))
* **core:** list a hook proxy only once the beacon has created it ([752a070](https://github.com/ViFiLabs/protocol/commit/752a070d0638be21c51f56ecdbb3b3a595ff6523))
* **governance:** compare a matching upgrade logic with the build too ([5672f22](https://github.com/ViFiLabs/protocol/commit/5672f22e0ed6c8ced46dab379e132d4ac440b678))
* **governance:** compare each upgrade logic with what its constructor builds ([c9956aa](https://github.com/ViFiLabs/protocol/commit/c9956aa9f125e779e5f5b2b656ab2ac89d312b7f))
* **governance:** compare the record's PoolManager with the core ([a48e79d](https://github.com/ViFiLabs/protocol/commit/a48e79ddc03075e40aa76bdf89ffa5393100e0fa))
* **governance:** refuse an empty answer for the oracle events ([5024219](https://github.com/ViFiLabs/protocol/commit/5024219561c154d8ec944a63642120167d001586))
* let the deployment check read a genesis with hook beacons ([ea4ed51](https://github.com/ViFiLabs/protocol/commit/ea4ed519645ce94cb2e92d875d2f97f982818686))
* **ssamm:** let the ssAMM beacon check run under forge script ([3d29689](https://github.com/ViFiLabs/protocol/commit/3d29689e9a3141bab669e7c6e9a3ee5ca1c75ce1))
* start each currency's hook search at its own name ([1193e4c](https://github.com/ViFiLabs/protocol/commit/1193e4c86b095ae1325a13ba25414b32b42c07ba))

## [0.7.0](https://github.com/ViFiLabs/protocol/compare/v0.6.0...v0.7.0) (2026-12-29)


### ⚠ BREAKING CHANGES

* **core:** the core address is a proxy, the ramp arguments move from the constructor to initialize, and 15 getters are gone.

### Features

* **core:** check a new logic contract against the proxy before it is queued ([175a2f4](https://github.com/ViFiLabs/protocol/commit/175a2f49607ebce1c5a7755087a32bb6dd3ea68e))
* **core:** compare the live role table with the compiled one ([6a9d2e0](https://github.com/ViFiLabs/protocol/commit/6a9d2e023735c616b7161a00fd531cc61820dda9))
* **core:** put MetaVifi behind a UUPS proxy ([da43b7f](https://github.com/ViFiLabs/protocol/commit/da43b7f945414bddce85f60be543a02b43c5d07e))
* **core:** refuse new logic that names another upgrader ([11419f7](https://github.com/ViFiLabs/protocol/commit/11419f784e7e01930d36902a3c2070a138d28551))
* **core:** remove the permanent upgrade lock ([6df0a8f](https://github.com/ViFiLabs/protocol/commit/6df0a8faf38bd063af9d6f5ccdef9701ca89e9a8))
* **governance:** refuse a Guardian with no code at deployment ([fdee4d7](https://github.com/ViFiLabs/protocol/commit/fdee4d75c9d4615824e915c5a01856088c1a8144))


### Bug Fixes

* **core:** check the numeric limits of the deployed core against config.toml ([9300c85](https://github.com/ViFiLabs/protocol/commit/9300c8514b6b9aa1b693210c96aba4596262387b))
* **core:** close the audit gaps of the upgrader and Guardian checks ([941becf](https://github.com/ViFiLabs/protocol/commit/941becf76e080bd832ccb45aa57241c41cd18892))
* **core:** close the upgrade-safety gaps of the proxied core ([be75871](https://github.com/ViFiLabs/protocol/commit/be758717a7fb73296da7125474ff8b3135985d6a))
* **core:** name the exact compare to drop when the upgrader moves ([d374f11](https://github.com/ViFiLabs/protocol/commit/d374f11a72ac72246dafb7b4014ae412203e80bf))
* **oracle:** keep a dropped print's signed time as the order floor ([0dfb7b9](https://github.com/ViFiLabs/protocol/commit/0dfb7b951df6ee341e026c9ac876b764de2d6526))
* **oracle:** keep a dropped print's signed time as the order floor ([d4043c1](https://github.com/ViFiLabs/protocol/commit/d4043c17f714a1afa42f8a355cf67c41eaa60c58))

## [0.6.0](https://github.com/ViFiLabs/protocol/compare/v0.5.2...v0.6.0) (2026-12-23)


### ⚠ BREAKING CHANGES

* **core:** remove terminateAt; every close locks and pays at spot

### Features

* **core:** add terminateAt, a paused close at a bounded lock rate ([056a0b5](https://github.com/ViFiLabs/protocol/commit/056a0b5bebd420810dd1b9b8c12aae6e225cda2d))
* **core:** add VifiKeeper.terminateAt for the Curator ([3e2f7df](https://github.com/ViFiLabs/protocol/commit/3e2f7df7103c57bbe2cd040d94bdc9eb26771793))
* **core:** add ViFiLens.terminationBand for the Curator's lock rate ([2b9acbb](https://github.com/ViFiLabs/protocol/commit/2b9acbbfff1f6fc2d2ad026868257a7ba54518dd))
* **core:** terminateAt, a paused Curator close at a bounded lock rate ([f198900](https://github.com/ViFiLabs/protocol/commit/f1989009aed39a4b8887e48c07ce7cc8cf0b3a66))
* **vault:** a fundingShortfall view for unpaid struck epochs ([9adfa16](https://github.com/ViFiLabs/protocol/commit/9adfa16dec7887427427d59aab051c041a0b66e3))
* **vault:** add fundingShortfall, the USDC a priced settlement epoch still waits for ([0adb86c](https://github.com/ViFiLabs/protocol/commit/0adb86c3f3855ddef1ccb4c57be52ed5a10704ad))


### Bug Fixes

* **ayc:** let the Curator remove an empty venue whose valuation read fails ([bd9e109](https://github.com/ViFiLabs/protocol/commit/bd9e109fa89c9856d103db7ace2ccb2ee1aaf391))
* **ayc:** let the Curator remove an empty venue whose valuation read fails ([2ce86ac](https://github.com/ViFiLabs/protocol/commit/2ce86acb539e9295d21d44f02a53b0dd2e973496))
* **core:** close a lapsed pending-loss record only on a loss past the vault claim ([79a5748](https://github.com/ViFiLabs/protocol/commit/79a5748812245d1cad5c31a7357cc46002b8c21b))
* **core:** close a lapsed pending-loss record only on a loss past the vault claim ([8493c4d](https://github.com/ViFiLabs/protocol/commit/8493c4d9531d68c2b3b0e5d76fcf0e54efd10da9))
* **core:** follow the termination signatures in the Certora raise slice ([562fd17](https://github.com/ViFiLabs/protocol/commit/562fd17423f703141a115b102cdc50c3b491a7ba))
* **core:** hold terminateAt to the band top while a loss past the vault's claim stands ([8c9c023](https://github.com/ViFiLabs/protocol/commit/8c9c02367389e9b8d1c83fd913604e054db2abc0))
* **core:** keep _lossPastVault within the stack of the coverage build ([1481e9f](https://github.com/ViFiLabs/protocol/commit/1481e9f0ef4c54810febcc376dd19ab137ae1d03))
* **core:** keep _lossPastVault within the stack of the coverage build ([334ec09](https://github.com/ViFiLabs/protocol/commit/334ec09826521d07f9bc86ea9871a3fba74eb0dc))
* **core:** make ViFiLens.terminationBand read the refusals terminateAt makes ([c6ffe2c](https://github.com/ViFiLabs/protocol/commit/c6ffe2ced2e5b4056a96b873c44b507cef58cea0))
* **core:** read the vault claim in realizationShare without the reserved float ([2d38d93](https://github.com/ViFiLabs/protocol/commit/2d38d939157bf0779cae45b29eee9cf5789d504f))
* **core:** refuse claimFiat and claimRent while a nonempty AYC venue is frozen ([c130a62](https://github.com/ViFiLabs/protocol/commit/c130a622603fa3bafba1805801c77b8924d93625))
* **core:** refuse claimFiat and claimRent while a nonempty AYC venue is frozen ([fc5fca8](https://github.com/ViFiLabs/protocol/commit/fc5fca8da2c5c7b28873cc0aab1458dd95a8bb2a))
* **core:** refuse terminateAt while a loss stands or a venue holding value is silent ([22252e4](https://github.com/ViFiLabs/protocol/commit/22252e48b6429f0dd96a0839c9a37e0e132e5ddd))
* **core:** skip a forced close while the loss past the vault claim is within the rounding allowance ([d3fc4a9](https://github.com/ViFiLabs/protocol/commit/d3fc4a9e99853e63467698d4edca69b25b0ac1b5))
* drop empty children before replaceChildren on the Issuer page ([fcf6f33](https://github.com/ViFiLabs/protocol/commit/fcf6f3391c3bdc1f0213bdba395e460919e333cb))


### Reverts

* **core:** remove terminateAt; every close locks and pays at spot ([e690738](https://github.com/ViFiLabs/protocol/commit/e69073825c50c14ff5b3f76ee06ada0b5da291af))

## [0.5.2](https://github.com/ViFiLabs/protocol/compare/v0.5.1...v0.5.2) (2026-12-15)


### Bug Fixes

* **governance:** give a Safe ETH before a proposal simulates as it ([39be3c9](https://github.com/ViFiLabs/protocol/commit/39be3c958d66daa94a03ac3b436484b7c6ac04dd))
* **governance:** give a Safe ETH before a proposal simulates as it ([cfb99a8](https://github.com/ViFiLabs/protocol/commit/cfb99a884580b996166eb4db9f03d7717728d2c2))

## [0.5.1](https://github.com/ViFiLabs/protocol/compare/v0.5.0...v0.5.1) (2026-12-14)


* release 0.5.1 ([86fa2c8](https://github.com/ViFiLabs/protocol/commit/86fa2c8aa8cf73f093c3f21427fa682cb1b621c7))

## [0.5.0](https://github.com/ViFiLabs/protocol/compare/v0.4.0...v0.5.0) (2026-12-14)


### ⚠ BREAKING CHANGES

* ISSUER_ACCOUNT, ISSUER_PASSWORD, ISSUER_SENDER and the check-issuer-sender target are removed from the Makefile. approve-issuer sends no transaction and sign-issuer-permit leaves the signature empty for every Issuer.

### Features

* **vpamm:** add the vpAMM constant-product maths and its tests ([990084a](https://github.com/ViFiLabs/protocol/commit/990084a3fbb776f10205e9bf622e17663b16fc7c))
* **vpamm:** keep a reserve ledger in the vpAMM hook, not yet wired in ([741e2bd](https://github.com/ViFiLabs/protocol/commit/741e2bd25ac5063895ef1b656be301c5d57b2339))
* write the Issuer's calls and permit as data, never sign or send as an Issuer ([b5c0a83](https://github.com/ViFiLabs/protocol/commit/b5c0a835b8fc0230eca160d72f65c3dedb08b74e))

## [0.4.0](https://github.com/ViFiLabs/protocol/compare/v0.3.0...v0.4.0) (2026-12-13)


### ⚠ BREAKING CHANGES

* **ayc:** a registry that holds four venues refuses a fifth listing with AYC__VenueLimitReached(4) until one is delisted.
* **core:** a registry that holds eight live currencies refuses a further admission until one of them terminates.
* **core:** see the selector renames of the commits that moved these errors into Errors.sol.
* **ayc:** the custom errors of the two adapters are renamed with a scope prefix, so their 4-byte selectors change. Callers and off-chain consumers that match the old selectors must use the new ones.
* **core:** the custom errors of the two tokens and the three math libraries are renamed with a scope prefix, so their 4-byte selectors change. Callers and off-chain consumers that match the old selectors must use the new ones.
* **governance:** the custom errors of the factory, keeper, governance and lens contracts are renamed with a scope prefix, so their 4-byte selectors change. Callers and off-chain consumers that match the old selectors must use the new ones.
* **vault:** the custom errors of the vault are renamed with a Vault__ prefix, so their 4-byte selectors change. Callers and off-chain consumers that match the old selectors must use the new ones.
* **ssamm:** the custom errors of the three hooks are renamed with a scope prefix, so their 4-byte selectors change. Callers and off-chain consumers that match the old selectors must use the new ones.
* **core:** the custom errors of the core and its libraries are renamed with a Core__ prefix, so their 4-byte selectors change. Callers and off-chain consumers that match the old selectors must use the new ones.
* **core:** the ABI of ssAMMHook, ViFiLens, VARQHook, ViFiFactory and the shared Errors library changes by name:
    - ssAMMHook.core() is metaVifi(); ViFiLens.core() is metaVifi()
    - ssAMMHook.NotCore() and VARQHook.NotCore() are NotMetaVifi()
    - ViFiLensStorage.ZeroCore() is ZeroMetaVifi()
    - Errors.ssAMM__ZeroCore() is ssAMM__ZeroMetaVifi()
    - Errors.AYC__WrongCore(address,address) is AYC__WrongMetaVifi(address,address)
    - ViFiFactory.vpAMMHookCoreMismatch(address,address,address) is vpAMMHookMetaVifiMismatch(address,address,address)
    - ViFiFactory.VARQHookCoreMismatch(address,address,address) is VARQHookMetaVifiMismatch(address,address,address)
    Selectors change, so compiled bytecode and mined hook addresses change with them.
* **core:** delete the three deprecated stubs
* **oracle:** RateProofRequestParams has two new fields, so OracleGate.bindProofRequest and OracleZk.registerProofRequest change their ABI, and ProofRequestBound has two new parameters.
* **ayc:** bound how fast one mark books a venue's gain
* **oracle:** RatePublished carries observedAt, OraclePrint stores the observation day, and every request bound to OracleZk must capture a date.
* **core:** theta is D / D0 of the ssAMM pool, not the rwaFiat reserve over the circulating vFiat, and theta_min is now a fraction of the genesis D. setThetaMin is a new Curator selector, genesisDOf a new storage slot and getter, and ThetaMinSet a new event. Theta no longer detects rwaFiat exit-depth loss.

* **ayc:** move the adapters' custom errors into Errors.sol ([9aab6cf](https://github.com/ViFiLabs/protocol/commit/9aab6cf2a4d85cb5aa290e859685f9b9c274e587))
* **core:** delete the three deprecated stubs ([537b884](https://github.com/ViFiLabs/protocol/commit/537b884b94613da5caabbb6449003ccac7cf4957))
* **core:** move the core's custom errors into Errors.sol ([c4b2860](https://github.com/ViFiLabs/protocol/commit/c4b28602e829818a401e055a4dfcd6e27973416a))
* **core:** move the errors named in the merged Sepolia funding test and the refusals runbook ([03b1ae8](https://github.com/ViFiLabs/protocol/commit/03b1ae8643370829a41d05b0b3fa9a1b96fc1df2))
* **core:** move the token and math libraries' errors into Errors.sol ([9a89e6f](https://github.com/ViFiLabs/protocol/commit/9a89e6f2f709f6f2a72ac8895bc9cb4cc60cb2d6))
* **core:** name the MetaVifi contract metaVifi, not core, in identifiers ([9f47956](https://github.com/ViFiLabs/protocol/commit/9f47956e2352b572a7334cc2065d597e54368bff))
* **governance:** move the factory, keeper, governance and lens errors into Errors.sol ([a2cfaf2](https://github.com/ViFiLabs/protocol/commit/a2cfaf2088395bdcfa5b9bd8d3231806f1cf8d83))
* **ssamm:** move the hooks' custom errors into Errors.sol ([f79487d](https://github.com/ViFiLabs/protocol/commit/f79487d9769d53f52462327c97cb8422c4151557))
* **vault:** move the vault's custom errors into Errors.sol ([ca569b6](https://github.com/ViFiLabs/protocol/commit/ca569b6eab9e83751b5e1b9c4160ba1e09a0d2b6))


### Features

* **ayc:** add the sUSDS adapter deploy recipe and a per-venue listing row ([c813a07](https://github.com/ViFiLabs/protocol/commit/c813a07c19b3187a843b5e192efcf8983bc80cbf))
* **ayc:** book a written-down venue's recovery back at the next trusted mark ([a7f63f1](https://github.com/ViFiLabs/protocol/commit/a7f63f1dbc2b292d894bc2149db1f549514e009d))
* **ayc:** bound how fast one mark books a venue's gain ([b7ef69f](https://github.com/ViFiLabs/protocol/commit/b7ef69f027f27b5952d9765cbe2e35280adfab0d))
* **ayc:** cap the venue registry at four ([0adbfdc](https://github.com/ViFiLabs/protocol/commit/0adbfdc1d397cd60e099463df59f96ab6fb502cc))
* **ayc:** emit AdapterWithdrawn for each venue a payout withdraws from ([5e286a7](https://github.com/ViFiLabs/protocol/commit/5e286a77507117f0f97d77417cea36b66e9be758))
* **ayc:** emit AdapterWithdrawn for each venue a payout withdraws from ([0e59ab0](https://github.com/ViFiLabs/protocol/commit/0e59ab01d30f783d0f3bb542cd1db3b8a43cbd45))
* **ayc:** expose the sUSDS adapter's premium bound ([fc373d3](https://github.com/ViFiLabs/protocol/commit/fc373d38c64e502585823b0f9b06f7fab36b2444))
* **ayc:** expose the sUSDS adapter's sUSDS and PSM3 ([d533f32](https://github.com/ViFiLabs/protocol/commit/d533f328178852c4d75bd35098d3f6da4c2c211a))
* **ayc:** give a retired or force-delisted venue a recovery door that books back what it owed ([5b542a4](https://github.com/ViFiLabs/protocol/commit/5b542a4894c45bfcf5bafa235877f03218a8a867))
* **ayc:** hold the second listing's cap to the core's ramp bound and check sUSDS order and bound ([9eff241](https://github.com/ViFiLabs/protocol/commit/9eff241eb0cb3f61137ae39b7a5af006bd83d423))
* **ayc:** let the Curator remove a silent venue with a zero watermark without a call to it ([149b562](https://github.com/ViFiLabs/protocol/commit/149b562ee65d3d778833e66d24d9a5c39efa7d09))
* **ayc:** let the Curator write a silent venue down through the mark's loss branch ([fa291ea](https://github.com/ViFiLabs/protocol/commit/fa291ea3e3749c4e554c23ab3a49c6f9fc4c9e4b))
* **ayc:** let the deployment verifier accept the sUSDS adapter ([c85d4fe](https://github.com/ViFiLabs/protocol/commit/c85d4fe44d16c2320382aa81786c24f11ea9b9a0))
* **ayc:** list sUSDS as the second AYC venue ([9cd4b1e](https://github.com/ViFiLabs/protocol/commit/9cd4b1eb2fcee515f0d6d89e34e62f172a36986e))
* **ayc:** read only the gain ceiling in a venue's valuation ([9b89227](https://github.com/ViFiLabs/protocol/commit/9b89227fad1aa929e446b346ad3cd308a8fd9907))
* **ayc:** write down and force-delist a venue that stays silent ([bd1f1a1](https://github.com/ViFiLabs/protocol/commit/bd1f1a189f0933f092dccdb70abd07a77f821e3f))
* **core:** add ViFiLens.idleUSDC, the size a payout takes without a venue pull ([975aaeb](https://github.com/ViFiLabs/protocol/commit/975aaeb7f9eb2a8d34b780629ae08071273f29d1))
* **core:** bound the OTC door prices and capacity in the setters ([313b5e1](https://github.com/ViFiLabs/protocol/commit/313b5e11e94174e95360e51015fc7c85278da417))
* **core:** bound the OTC door prices and capacity in the setters ([ce4b0ba](https://github.com/ViFiLabs/protocol/commit/ce4b0baafe3b0e2fb065f12123d1ceb30d2ec3c7))
* **core:** cap the registry at eight live currencies ([98c6c8e](https://github.com/ViFiLabs/protocol/commit/98c6c8e5ea8c62df825cac43b09f0a2c04364ce0))
* **core:** close a currency when a loss stays pending past a window ([f7d748c](https://github.com/ViFiLabs/protocol/commit/f7d748cc67c598f7fcc53b0c057d48ffc687bf76))
* **core:** close a currency when a loss stays pending past a window ([4eacc23](https://github.com/ViFiLabs/protocol/commit/4eacc23aa0f276541489abbd92ef5a9dd7393bb9))
* **core:** emit an event from the float, fee and registration doors that changed a ledger silently ([cfdc2fc](https://github.com/ViFiLabs/protocol/commit/cfdc2fce627d690a98852329b278eaeec1e00143))
* **core:** emit events from the silent float, fee and registration doors and refuse two zero addresses ([8b07412](https://github.com/ViFiLabs/protocol/commit/8b0741202ea185284152e9e9463becaad2d32eb5))
* **core:** Guardian pause mechanics: one rule, every door classified ([9b043af](https://github.com/ViFiLabs/protocol/commit/9b043af6ffca281dc81cc0e051ed969dcaa369bd))
* **core:** let the Curator set a currency's alpha fee split ([a4f321f](https://github.com/ViFiLabs/protocol/commit/a4f321fdd7ff10f7d0922b52a23cca22e4eaed17))
* **core:** let the Curator set a currency's alpha fee split ([02dfa16](https://github.com/ViFiLabs/protocol/commit/02dfa16f06c268eb3fc37ae2b88ebe6c603b9344))
* **core:** measure theta as the ssAMM pool's invariant against its genesis, with a governed floor ([c601b19](https://github.com/ViFiLabs/protocol/commit/c601b19bf30057a3ba84aef1fec65ca0abb90a8c))
* **core:** report the loss that stands past the vault's claim at each mark and termination door ([631ad48](https://github.com/ViFiLabs/protocol/commit/631ad48b7c3f38683dbc5a1a1be5fe9d24c89e13))
* **core:** report the mark's unbooked shortfall once per mark ([e7e5930](https://github.com/ViFiLabs/protocol/commit/e7e5930983b36133a77f8bac13cf1df66f1de123))
* **governance:** add the Safe batch proposal for the Curator's alpha split ([79503cd](https://github.com/ViFiLabs/protocol/commit/79503cd816e7e0d62ccd5b2bf90acce82840aabb))
* **governance:** cap the Curator execution delay at 3 days and floor a venue's freeze window at it ([84a1cf7](https://github.com/ViFiLabs/protocol/commit/84a1cf7554c921b514657d0a491bd7e3dedb15d8))
* **guarantor:** emit LiquidityModified and CooldownInitiated from the core's Guarantor doors ([2dd0bcd](https://github.com/ViFiLabs/protocol/commit/2dd0bcdbc1a0fc7c38dee4482d66c2a1e0bc0f0d))
* **guarantor:** emit LiquidityModified and CooldownInitiated from the core's Guarantor doors ([1a90dde](https://github.com/ViFiLabs/protocol/commit/1a90dde9204ae4726bd847ca5be378a581785ef1))
* **oracle:** make the observation date format and maximum source age part of each currency's proof request ([4860a67](https://github.com/ViFiLabs/protocol/commit/4860a6758bcd529988fc1f2abc8a7916e159c181))
* **oracle:** need the Guardian's approval for an anchor reset beyond the band ([cd0dbfb](https://github.com/ViFiLabs/protocol/commit/cd0dbfb8e9f78e3cffcfb35a64c3c2ab449b812a))
* **oracle:** need the Guardian's co-sign for an anchor reset beyond the band ([f98aa8d](https://github.com/ViFiLabs/protocol/commit/f98aa8df093df056a9ecbd38eddde804f1a63e54))
* **oracle:** refuse a print whose source observation date is missing or too old ([08b500f](https://github.com/ViFiLabs/protocol/commit/08b500f052304e1c5d5d3eac93ae95452e9e0259))
* **oracle:** refuse a source age under one day and derive the cap from the gate ([a8064ba](https://github.com/ViFiLabs/protocol/commit/a8064ba287d4a602c4e16b77cc311a6bd4d914da))
* **oracle:** require a date capture, format and age in each currency file before it binds ([03fe6e2](https://github.com/ViFiLabs/protocol/commit/03fe6e2b535bfdb5fb322f0ac8cc67021e3e43ad))
* **ssamm:** hold a leg the token refuses and still pay the other leg on exit ([5317ad0](https://github.com/ViFiLabs/protocol/commit/5317ad07de5933d9756908b14d8937e8d82ddcf8))
* **ssamm:** hold a leg the token refuses and still pay the other leg on exit ([eab0875](https://github.com/ViFiLabs/protocol/commit/eab0875833c5184b482e8c9c713517722095e6d1))


### Bug Fixes

* **ayc:** admit a silent-venue write-down a day before its freeze window ends ([6ee0f31](https://github.com/ViFiLabs/protocol/commit/6ee0f31fe2598921ee3944c6e937282008fd9615))
* **ayc:** carry a recovery's unbooked claim into the pending gain ([3c082ec](https://github.com/ViFiLabs/protocol/commit/3c082ec4cc01223c9360b2669f781a402e73e1b6))
* **ayc:** derive the launch venue gas caps from the narrow read ([1916443](https://github.com/ViFiLabs/protocol/commit/19164435894bd8259141cd7f5d50450d755991b7))
* **ayc:** expose the silence stamp, report the carried recovery, and name the floor errors for what they check ([e2a2f58](https://github.com/ViFiLabs/protocol/commit/e2a2f58d431879b5ce3ceba8b7ee2b87143bd31a))
* **ayc:** lower a venue's written-down amount when a payout books its value back ([d2ed4bb](https://github.com/ViFiLabs/protocol/commit/d2ed4bb44295fe5449520ee500736c57a450a7f8))
* **ayc:** re-derive the launch venue gas caps after the admission row grew a word ([7ca0632](https://github.com/ViFiLabs/protocol/commit/7ca063217d83163171630464a00858183e6082c1))
* **ayc:** read a venue that answers with less than one word as silent ([503fada](https://github.com/ViFiLabs/protocol/commit/503fadac2e360684cc8b339bcca14d4509b3573b))
* **ayc:** read a venue that answers with less than one word as silent (lands [#434](https://github.com/ViFiLabs/protocol/issues/434) on main) ([d5b404c](https://github.com/ViFiLabs/protocol/commit/d5b404cc8e88edf0a2c55f9024bc2424c4922773))
* **ayc:** refuse a freeze window below the Curator delay cap plus the write-down lead ([50e29ec](https://github.com/ViFiLabs/protocol/commit/50e29eca62df4d3eb1b77be80f0b22d2235ecee1))
* **ayc:** retire a dead venue for good and carry a gain paid inside a withdrawal ([0168af9](https://github.com/ViFiLabs/protocol/commit/0168af924c082ef93c14d78f4f6d40190d68c949))
* **ayc:** set the adapter allowances through SafeERC20 ([7369745](https://github.com/ViFiLabs/protocol/commit/7369745827fa5ba7638cf983a3f60a1a91209faf))
* **ayc:** set the adapter allowances through SafeERC20 ([ec3b89b](https://github.com/ViFiLabs/protocol/commit/ec3b89be399ef60264064fae4f424b55c8f75dd1))
* **ayc:** verify_deployment reads back the sUSDS adapter's PSM3 and sUSDS ([6fbac58](https://github.com/ViFiLabs/protocol/commit/6fbac589fbca447ad335ff0cb6cf008c313a7c13))
* **core:** book a payout's venue friction on the Vault's stages once the float is gone ([d504880](https://github.com/ViFiLabs/protocol/commit/d5048801a2ca508330bfd8d0021f9614c0e85890))
* **core:** book a payout's venue rounding on the Vault's stages once the float is gone ([9337b53](https://github.com/ViFiLabs/protocol/commit/9337b539732c498a4341b99b518f4c1c7ad8983a))
* **core:** cap the ssAMM commitment lock at admission ([7fb6d8e](https://github.com/ViFiLabs/protocol/commit/7fb6d8e5ce9c7314e08bf0bc8dc88326ecb00622))
* **core:** clip a reverse OTC fill at the top of the effect band ([3c43c36](https://github.com/ViFiLabs/protocol/commit/3c43c36b35e76e8f9194569fd7afe187e027331d))
* **core:** compute the vFiat-first rho without a floored divisor ([262e2cd](https://github.com/ViFiLabs/protocol/commit/262e2cd9e2bb296f99167cc5c931ecc24bd356ce))
* **core:** fit registerCurrency and terminationPending in the stack without via-IR ([629eecb](https://github.com/ViFiLabs/protocol/commit/629eecbf60c4e898ea714fc7c696c7ae793b4ab2))
* **core:** fit registerCurrency and terminationPending in the stack without via-IR ([aa4eaef](https://github.com/ViFiLabs/protocol/commit/aa4eaefda67bc950c384f3034507e94348865a1c))
* **core:** hold addDepth and removeDepth to the OTC capacity cap ([5cb163c](https://github.com/ViFiLabs/protocol/commit/5cb163c5dc3f162bd35bec11500b0ea11ded726a))
* **core:** ignore rounding dust in the pending-loss record and keep it through a silent venue ([54c345e](https://github.com/ViFiLabs/protocol/commit/54c345e7e269027cfa7f001071a66b12d216e499))
* **core:** leave the role-only doors outside the Guardian pause ([b58dc3d](https://github.com/ViFiLabs/protocol/commit/b58dc3d109faece3ce0a722183fdf8995a2a90ae)), closes [#378](https://github.com/ViFiLabs/protocol/issues/378)
* **core:** measure a pending termination against the whole grace window ([8db6091](https://github.com/ViFiLabs/protocol/commit/8db6091c4275600cffd1608752625be000778ff5))
* **core:** read the books at a mark with a record open instead of clearing it ([871e5d4](https://github.com/ViFiLabs/protocol/commit/871e5d4af2ffeb730d00334b5871fa07dfd34c0b))
* **core:** read the books at every mark without a shortfall, against the mark's own backing ([294a370](https://github.com/ViFiLabs/protocol/commit/294a370bfcf709196d74b1b1dc7f6f69b028c1ae))
* **core:** recompute both hooks' addresses before the Issuer signs the permit ([b305956](https://github.com/ViFiLabs/protocol/commit/b30595689056aa0b7564a243a81a84320684dd68))
* **core:** recompute both hooks' CREATE2 addresses before the Issuer signs the permit ([229e75f](https://github.com/ViFiLabs/protocol/commit/229e75f09781734457cd0832d85fe1fc5ba7339b))
* **core:** refuse a pause ceiling below the Curator delay cap at construction ([a0d9c55](https://github.com/ViFiLabs/protocol/commit/a0d9c551820ad8352e1c65425f9e50d22cbc9a93))
* **core:** refuse a zero core in ssAMMHook.bindCurrency and a zero governance in the VifiKeeper constructor ([fa2b68c](https://github.com/ViFiLabs/protocol/commit/fa2b68c47acd70aa27f1e3896269efe766e9eb0f))
* **core:** refuse claimFiat while the Guardian pause is on ([6488bfd](https://github.com/ViFiLabs/protocol/commit/6488bfd10a31d3bb4541a54615797830418f9c55)), closes [#378](https://github.com/ViFiLabs/protocol/issues/378)
* **core:** repoint the GuarantorLib test at the moved Addresses file ([ae0b3a1](https://github.com/ViFiLabs/protocol/commit/ae0b3a19dd5f3c205efd64dc7a50e34d063fa3a2))
* **core:** report the loss standing past the claim once, from the books ([f647716](https://github.com/ViFiLabs/protocol/commit/f64771691fe3b92fed0fae2c55648cdba7b23e6b))
* **governance:** compare no delay with config in the deployment verifier ([5b412cd](https://github.com/ViFiLabs/protocol/commit/5b412cdb9fd87d6d7858ef651642b4612290ba00))
* **governance:** compare the Curator delay with the config at genesis only ([007af06](https://github.com/ViFiLabs/protocol/commit/007af06b43930ba189b991fd1ee83feebc62dc18))
* **governance:** count a pending grant delay when proposing the role delays ([b982ab9](https://github.com/ViFiLabs/protocol/commit/b982ab968a42e56162671ed777cbb0b39ae4c03b))
* **governance:** read the grant delays past the longest pending cut ([07f4571](https://github.com/ViFiLabs/protocol/commit/07f4571190142feda1d788ef0ff98056e325c86c))
* **guarantor:** refuse the Guarantor doors and the ssAMM sweep while the Guardian pause is on ([b869486](https://github.com/ViFiLabs/protocol/commit/b8694864153690cb8f4d24941219eddb35f466d9)), closes [#378](https://github.com/ViFiLabs/protocol/issues/378)
* keep the exit root and the ssAMM Newton step compilable without the IR pipeline ([36cde5a](https://github.com/ViFiLabs/protocol/commit/36cde5ab050a03ce7069445e21ea63be1a0298a7))
* **oracle:** bound the admitted rate and size the exit root exactly ([976798f](https://github.com/ViFiLabs/protocol/commit/976798fc528874712f86b1c28d675f61bc93790a))
* **oracle:** judge a stored print only under the epoch that signed it ([9c861d2](https://github.com/ViFiLabs/protocol/commit/9c861d2f5090e9628624f767683e4da8488c3763))
* **ssamm:** admit only the core's factory as the initializer of a hook's pool ([cbe5004](https://github.com/ViFiLabs/protocol/commit/cbe500431dbd0197ad4efc2c55d7f680f7d93ff1))
* **ssamm:** admit only the core's factory as the initializer of a hook's pool ([ba601c8](https://github.com/ViFiLabs/protocol/commit/ba601c84752d2f83ad07330a92178d37dc78835b))
* **ssamm:** answer zero from claimableRent for the locked address(0) row ([eb071c6](https://github.com/ViFiLabs/protocol/commit/eb071c638739fa2fbee511baa7078a15f04e2299))
* **ssamm:** pay each held leg on its own in claimEscrow and shorten the escrow NatSpec ([22c925b](https://github.com/ViFiLabs/protocol/commit/22c925bccfe739d4c8a7eadaee66b8de6b7cfc45))
* **ssamm:** refuse swaps and new liquidity while the Guardian pause is on ([4252781](https://github.com/ViFiLabs/protocol/commit/4252781ed4f7356d876fba6a9246d523888cc429))
* **ssamm:** sign the HookSwap amounts as IHookEvents defines ([ec452b1](https://github.com/ViFiLabs/protocol/commit/ec452b10505e1154d832c81a1792a4b8c471a288))
* **ssamm:** sign the ssAMMHook HookSwap amounts as IHookEvents defines ([3acc4ff](https://github.com/ViFiLabs/protocol/commit/3acc4ff4708e404260def0de14f2b1975389ec0b))
* **vault:** cap one accrual's management fee and refuse the vault as receiver ([31e5508](https://github.com/ViFiLabs/protocol/commit/31e55081e34545bff0bbd4edd3ab2910c3ee3ea8))
* **vault:** charge each epoch the exit fee it opened with ([302b132](https://github.com/ViFiLabs/protocol/commit/302b13289d214a5d9d1bcc75b50799b475c01157))
* **vault:** charge each epoch the exit fee it opened with, and hold the depth fee floor on each fee ([8caca55](https://github.com/ViFiLabs/protocol/commit/8caca55f8b1df8021ffc0f536366a93455e9b770))
* **vault:** claim the ERC-7575 interface id ([89f34c6](https://github.com/ViFiLabs/protocol/commit/89f34c64885f2723fd7d0fa5776a8dd034c90697))
* **vault:** claim the ERC-7575 interface id, with two core clean-ups ([a1c904d](https://github.com/ViFiLabs/protocol/commit/a1c904d8d399f716804a6577042ffb960977e3bd))
* **vault:** hold the depth fee floor on each of the entry and exit fees ([12437e0](https://github.com/ViFiLabs/protocol/commit/12437e0ad8f63941502e00dd5142aa58e6db8332))
* **vault:** refuse every mutating vault entry a user can call while the global pause is on ([05fc142](https://github.com/ViFiLabs/protocol/commit/05fc1422ca27ffc1aa95843c39e26bfafe4ef1c7)), closes [#378](https://github.com/ViFiLabs/protocol/issues/378)
* **vault:** refuse setEpochTiming while the global pause is on ([9e34be3](https://github.com/ViFiLabs/protocol/commit/9e34be3ea64f0c2d28184389c5399d989e1d3bf2))
* **vfe:** sign the VARQHook HookSwap amounts as IHookEvents defines ([a175525](https://github.com/ViFiLabs/protocol/commit/a1755255eb1eef6924f3ad7967fc137a0bf6cd39))
* **vpamm:** refuse swaps while a Uniswap protocol fee is set on the pool ([48192c7](https://github.com/ViFiLabs/protocol/commit/48192c7d378e29ce8ed33d4bb8988330fac269e6))
* **vpamm:** refuse swaps while a Uniswap protocol fee is set on the pool ([b467e68](https://github.com/ViFiLabs/protocol/commit/b467e682555544978578b1307758cfa1ad9b8bdd))


### Performance

* **core:** skip terminated entries in the raise's depth loops ([2d5f5d6](https://github.com/ViFiLabs/protocol/commit/2d5f5d6319eef5ef2d3ef1c00269c73c7f8078f5))
* **vfe:** pay the VARQ output straight into the PoolManager ([e0aa6ec](https://github.com/ViFiLabs/protocol/commit/e0aa6ecae3d09c64215f003ac5155da7b67fc137))
* **vfe:** pay the VARQ output straight into the PoolManager ([1169b53](https://github.com/ViFiLabs/protocol/commit/1169b531f6bccf0b32fa2f6d6d04ba21d01e4903))

## [0.3.0](https://github.com/ViFiLabs/protocol/compare/v0.2.1...v0.3.0) (2026-12-01)


### ⚠ BREAKING CHANGES

* **ayc:** set each venue's gas caps at twice its measured use and lower the compiled minimums
* **ayc:** bound the venue listing over the real mark paths and cap it at five
* **ayc:** hold ten venues, bound a listing by the mark and check fund gas per venue
* **ayc:** fold the venue gas-cap raise into stepAdapterCap
* **core:** price OTC fills at the core mint and street prices

### Features

* **ayc:** fold the venue gas-cap raise into stepAdapterCap ([5cebe62](https://github.com/ViFiLabs/protocol/commit/5cebe62078d2bceaf2a4e692bca7ae9f42159f0f))
* **ayc:** give each venue its own gas caps and let the Curator raise them ([4345421](https://github.com/ViFiLabs/protocol/commit/4345421c2fa87858d68f25ada26588c17b450361))
* **ayc:** hold ten venues, bound a listing by the mark and check fund gas per venue ([c29c0dd](https://github.com/ViFiLabs/protocol/commit/c29c0dd572372bcfa43cb2acba6a31dcff8e825a))
* **ayc:** leave room at listing to double every venue gas cap ([ef1b88d](https://github.com/ViFiLabs/protocol/commit/ef1b88d0dab6a05a58f0cb9fffb36ef2ea13d1ca))
* **core:** absorb a loss past the Vault claim through the rent, then the holders' claims ([1bed922](https://github.com/ViFiLabs/protocol/commit/1bed9225422a2026c03bb391f7fccc1499f145fc))
* **core:** add sLossU to Currency, zeroed at registration ([e8a0655](https://github.com/ViFiLabs/protocol/commit/e8a0655cd3d33faaa4256c7a834ad02634467d4e))
* **core:** book the holders' cut at the raise ([e3f8e30](https://github.com/ViFiLabs/protocol/commit/e3f8e30b8d0ab655ce37c1ae674e7f01c348e6fc))
* **core:** make the manager purse wait with the reservation ([c001272](https://github.com/ViFiLabs/protocol/commit/c0012725c319eaf60896530dcc9e49f59054aa2f))
* **core:** refuse a rent claim while a loss past the Vault claim is not booked ([863005c](https://github.com/ViFiLabs/protocol/commit/863005cbe07ab24af5259bb2fb012b8600673eca))
* **core:** share a rent write-down pro-rata among a currency's Guarantors ([bbf9fd0](https://github.com/ViFiLabs/protocol/commit/bbf9fd0a7f6273d21f7e1fcd4ff1d231caad445e))


### Bug Fixes

* **ayc:** bound aggregate quote rounding from float ([c09d1b5](https://github.com/ViFiLabs/protocol/commit/c09d1b5578653a9a137a79f8d5f4335fb95e7d41))
* **ayc:** bound the venue listing over the real mark paths and cap it at five ([a8c6414](https://github.com/ViFiLabs/protocol/commit/a8c6414f5fdec5b3c73e795bfa4bfcf23bdc7810))
* **ayc:** bound what a venue withdrawal consumes and retry it in full ([93fa192](https://github.com/ViFiLabs/protocol/commit/93fa1929c3637386c58b6cb47df3bb41d30bde4c))
* **ayc:** cap the gas of each venue call and floor the paths that write from a read ([c1c301f](https://github.com/ViFiLabs/protocol/commit/c1c301fac151be2f62bf437717cefa374fe18194))
* **ayc:** complete a delisting when the sweep reverts with data ([4492233](https://github.com/ViFiLabs/protocol/commit/449223323d61bccc1076a5c0ff6aad1aab37d03c))
* **ayc:** floor the gas of the raise's two write-down passes and of the residual read ([501a3ea](https://github.com/ViFiLabs/protocol/commit/501a3ea850432013abd7204bb5c7520e86847dc6))
* **ayc:** keep the float buffer floor idle in deployIdle ([ce1aaa0](https://github.com/ViFiLabs/protocol/commit/ce1aaa023a958b0261463a8a126334d89c4e9b8c))
* **ayc:** leave a venue balance worth no raw USDC unit out of the sweep's redeem ([012d0d3](https://github.com/ViFiLabs/protocol/commit/012d0d3c7c2b68518ecec4b26dfcd915d4b768ff))
* **ayc:** refuse a deposit the venue does not credit at par ([f115b4a](https://github.com/ViFiLabs/protocol/commit/f115b4a95052cdc7c29eae7618e712d5cf31e657))
* **ayc:** retain payout loss and paid gain for marking ([e9a1e4b](https://github.com/ViFiLabs/protocol/commit/e9a1e4b485a546400374fbffe9f57435caff9fbd))
* **ayc:** retry a venue that refused a part of the payout ([0a7de92](https://github.com/ViFiLabs/protocol/commit/0a7de92f4cf5adade4f09e3d55e422d65810f5a0))
* **ayc:** set each venue's gas caps at twice its measured use and lower the compiled minimums ([79ae785](https://github.com/ViFiLabs/protocol/commit/79ae785bc627b9bdc8df900ed17cd07106cbd0e9))
* **ayc:** set Prime's gas caps at twice its heaviest measured call ([9ea1760](https://github.com/ViFiLabs/protocol/commit/9ea176042c02c3165dbda758a218cda61bf14fee))
* **ayc:** sweep a venue left above its gain ceiling to the core at delist ([b19137b](https://github.com/ViFiLabs/protocol/commit/b19137bad72f339590ca357c0aa63bf1a42cd509))
* **core:** allow for the floored redemption leg of the position in liquidCapacity ([e5dbce5](https://github.com/ViFiLabs/protocol/commit/e5dbce508ce67502e74d4e701992c973501a8de8))
* **core:** bind addDepth to allocator price band ([48b8555](https://github.com/ViFiLabs/protocol/commit/48b85550711b9111108905980c1356df5e361a63))
* **core:** bound allocator depth operations ([7debb9c](https://github.com/ViFiLabs/protocol/commit/7debb9c16bf98c04205c55a1ad617f401084fe05))
* **core:** buy back whole dollars of redemption token in the exact-in exit ([2b9eaa3](https://github.com/ViFiLabs/protocol/commit/2b9eaa3b67d6b7032c05b64a825d8aa3b07600c8))
* **core:** cap allocator depth removal exit impact ([565c42c](https://github.com/ViFiLabs/protocol/commit/565c42c2ff1fe882897ee1cc0da8ca48a2a0f09d))
* **core:** cap the OTC desk's standing effect on nav() at 5 bps and clip fills to it ([e889b87](https://github.com/ViFiLabs/protocol/commit/e889b870b069d88933756158e34ed58ed7befe1d))
* **core:** decide forced termination on exit-value equity, not a spot-priced capacity ([9815e88](https://github.com/ViFiLabs/protocol/commit/9815e884d9c99fb567683f1edd3a72135b8094eb))
* **core:** hold back the wei margin on the surplus side of liquidCapacity ([9c5df38](https://github.com/ViFiLabs/protocol/commit/9c5df38f3ef2a6b02da3e6ef8b7bf52f649efad0))
* **core:** keep a live position's spot-priced depth out of a holder's payout ([ceddd5d](https://github.com/ViFiLabs/protocol/commit/ceddd5daa1292799ef474ee08cf59549d1a2c716))
* **core:** pay what the fiat left covers when the exit buy-back rounds against the exercise ([6648e99](https://github.com/ViFiLabs/protocol/commit/6648e9976e4aac691583ef5ebfb0766d9753ebd3))
* **core:** price OTC fills at the core mint and street prices ([722ded0](https://github.com/ViFiLabs/protocol/commit/722ded0579305670dd4448360b1454bdc9d76024))
* **core:** refuse a cut fiat claim while any currency is still live ([18ff5d5](https://github.com/ViFiLabs/protocol/commit/18ff5d55550b5f395b11bfa6c960dcfb37cbcf66))
* **core:** refuse a ssAMM hook whose amplification differs from the signed ssammA ([84fb93a](https://github.com/ViFiLabs/protocol/commit/84fb93a9c4fccb375af0d1ea7eb98a76dd5846d5))
* **core:** restore the via-IR test build after the factory gate pin ([7d5446e](https://github.com/ViFiLabs/protocol/commit/7d5446e2f216b8f8026711c83ef797218516bc0b))
* **core:** run the theta breach total down during a recovery ([7b11b22](https://github.com/ViFiLabs/protocol/commit/7b11b22bba38e8762b422db14cb858493a70326b)), closes [#395](https://github.com/ViFiLabs/protocol/issues/395)
* **core:** scale the surplus test by the share of the position the residual draws ([5516e5d](https://github.com/ViFiLabs/protocol/commit/5516e5d6d084507c62044d4c4af77249754448f3))
* **core:** size liquidCapacity from what a pull returns, not spot rho ([1dd7129](https://github.com/ViFiLabs/protocol/commit/1dd71295db62c53731d6562f0466bb002440773b))
* **core:** split a raise's write-down over the losing venues pro-rata ([a66dff0](https://github.com/ViFiLabs/protocol/commit/a66dff08056428d68e7381113b5fa49b7f2f9cd2))
* **factory:** pin the canonical OracleGate at admission ([7428d66](https://github.com/ViFiLabs/protocol/commit/7428d6610c2b34146b66362809cc30bfd6e6727e))
* **oracle:** accept unchanged prints after a budget retune ([ff8b471](https://github.com/ViFiLabs/protocol/commit/ff8b4717d305d29fe6fbf92eb2d8118fbe56f1c3))
* **oracle:** activate an accepted print after a delay, ordered against the last accepted print ([9be844d](https://github.com/ViFiLabs/protocol/commit/9be844d130a4ff7ad9c1df59021fc849cab490d4)), closes [#391](https://github.com/ViFiLabs/protocol/issues/391)
* **oracle:** include the activation delay in the timing check and document the public window ([4e9c825](https://github.com/ViFiLabs/protocol/commit/4e9c8252856b73863e0de5cce8f2b0c35d0841d9)), closes [#391](https://github.com/ViFiLabs/protocol/issues/391)
* **oracle:** let the Curator re-anchor the gate to a proven print beyond the band ([a26e615](https://github.com/ViFiLabs/protocol/commit/a26e61545a14b034350b0fabc2f781386a3d5267)), closes [#396](https://github.com/ViFiLabs/protocol/issues/396)
* **oracle:** refuse a proof claim from a retired verifier epoch ([c9798ff](https://github.com/ViFiLabs/protocol/commit/c9798ff4a8cc3b901c61785bdf3e8eacb62b9d4e)), closes [#391](https://github.com/ViFiLabs/protocol/issues/391)
* **oracle:** require the move budget to cover the band ([fb8dcfe](https://github.com/ViFiLabs/protocol/commit/fb8dcfe7ff3475d5294a1b2295671462ab3b3832))
* remediate the Cyfrin audit findings ([b05319c](https://github.com/ViFiLabs/protocol/commit/b05319c3ab5f108ed99b09cea0a5ac0d99329b5c))
* **ssamm:** refuse swaps on terminated currencies ([c652b5c](https://github.com/ViFiLabs/protocol/commit/c652b5c271cc5e5edb32fcb68185332951169963))
* **vault:** close one-unit claims with a dust write-off ([f6d6df7](https://github.com/ViFiLabs/protocol/commit/f6d6df7eb3c5836543e5124dd8096305c4a79ef1))
* **vault:** count only each venue's unmarked gain in the previews ([621de0b](https://github.com/ViFiLabs/protocol/commit/621de0bd97c24d406f2b70a0fcee473f3421608e))
* **vault:** count the paid-out venue gain in the deposit and mint previews ([ed955e0](https://github.com/ViFiLabs/protocol/commit/ed955e0ceaa7812dd4309cfe5615d4fe4f88e4a5))
* **vault:** fund the epoch once in fulfillEpoch and pin the heaviest mark path ([7d356de](https://github.com/ViFiLabs/protocol/commit/7d356dedca9a559d5dcc3184fd5aa9f206102338))
* **vault:** gate share pricing during pending termination ([6b76329](https://github.com/ViFiLabs/protocol/commit/6b7632967f3ab174d2f09f9fbd7f8419201f2dce))
* **vault:** hold depth for any eligible unpriced epoch, not only the settlement epoch ([c6fa361](https://github.com/ViFiLabs/protocol/commit/c6fa3612f2253734c80e375aa930f2b6e59a49b0))
* **vault:** price shares from gross fiat exit value ([f0fe17b](https://github.com/ViFiLabs/protocol/commit/f0fe17ba1f2747f73734de6fd9c4b867218c2acd))
* **vault:** read the venue read cap from the registry with no fallback ([1a2fdb4](https://github.com/ViFiLabs/protocol/commit/1a2fdb46c398f1cbc3859e168659b2c6c5cc6381))
* **vault:** report zero maxDeposit and maxMint while a termination is pending ([2722472](https://github.com/ViFiLabs/protocol/commit/2722472a126fc46f04844db433e0fefb64396f20))
* **vault:** validate redemption controllers and correct fee accounting ([98a9087](https://github.com/ViFiLabs/protocol/commit/98a908717382900c01261720be178659fb99e589))
* **vpamm:** keep the funding rate unchanged when the oracle is stale ([3d96ecd](https://github.com/ViFiLabs/protocol/commit/3d96ecda157e913023ea5cd8d7a28cae1a974eeb)), closes [#413](https://github.com/ViFiLabs/protocol/issues/413)
* **vpamm:** stop the funding subsidy at the equilibrium crossing ([1638d08](https://github.com/ViFiLabs/protocol/commit/1638d08f3407ce7f3358bb06fc289e9c1e69d68b))

## [0.2.1](https://github.com/ViFiLabs/protocol/compare/v0.2.0...v0.2.1) (2026-10-26)


### Bug Fixes

* **core:** refactor - split the core interface into per-domain slices ([4d32631](https://github.com/ViFiLabs/protocol/commit/4d3263140227c7734cc2fdc2223d09bc1baf0a02))
* **core:** toll the cure window on global pause, pay the last claim ([b8254d9](https://github.com/ViFiLabs/protocol/commit/b8254d94ace13d70dfce49b21d19238646b18516))
* split the Sepolia mocks into a chain step and a currency step ([09ef392](https://github.com/ViFiLabs/protocol/commit/09ef392ae383ba8b941d93cc902be0decfc09db0))

## [0.2.0](https://github.com/ViFiLabs/protocol/compare/v0.1.0...v0.2.0) (2026-10-25)


### ⚠ BREAKING CHANGES

* **ayc:** the MetaVifi constructor takes a RampParams argument. AycLib.listAdapter takes the watermark mapping and no longer takes USDC.
* **ssamm:** VifiKeeper's constructor takes Permit2, createCurrency takes an IssuerPermit and addLiquidity a DepositPermit; approve-issuer approves Permit2 and sign-issuer-permit is new.
* **ayc:** `aycValue()` and `aycFrozenHeld()` are removed from `IAYCRegistry`; read `total` and `frozenHeld` from `aycStatus()`.
* **ayc:** `AdmissionParams` gains `freezeWindow`, and the deploy config requires `[ayc].freeze_window`.
* **ayc:** `aycSilentHeld` is now `aycFrozenHeld`, and `AYC__SilentVenueHeld` and the vault's `SilentVenueHeld` are now `AYC__VenueFrozen`. Vault deposits and mints revert while a venue is frozen.
* **ayc:** contraction, collectManagerFee and fulfillEpoch can now revert where they did not. An unreadable venue that holds value used to leave contraction open.
* **ayc:** AdmissionParams has a third field, so the listAdapter selector and the AdapterListed event change.
* **ayc:** Adapter admission and deposits use explicit venues. Adapter constructors read gain limits from core admission rows.
* **vault:** merge vault governance ([#231](https://github.com/ViFiLabs/protocol/issues/231))
* **vault:** VifiUSDC's constructor takes a governance address, and NotDeployer is replaced by NotGovernance(caller, selector).
* **vault:** replace the rented Yearn strategy with vifiUSDC
* **core:** quote lambda from ViFiLens
* **vfe:** ViFiRouter.usdcToFiat and fiatToUsdc are gone. Route through the VARQ pool and the ssAMM with any v4 router.
* **vfe:** a direct call to expansion or contraction outside a v4 lock reverts NotInLock, including an OTC-only fill and a dust exit.
* **vfe:** permissionless expansion and contraction, paid by callback
* **core:** bind VifiKeeper by address, not by a role the Admin controls
* **vpamm:** only MetaVifi may swap or add depth on the vpAMM
* **core:** VifiKeeper opens every non-swap lock, and MetaVifi holds the vpAMM position directly
* **guarantor:** the Guarantor doors admit only the bound keeper
* **ssamm:** Guarantor liquidity through VifiKeeper, keyed to the owner, with the seed at birth and canon's τ exit
* **vfe:** `ViFiFactory.CurrencyParams` replaces `name` and `symbol` with a single `code`, and the registry id is now `keccak256(bytes(code))` rather than `keccak256(bytes(symbol))`. `config/<x>.config.toml` replaces the `[currency].name`/`.symbol` keys with `[currency].code`. Every currency id changes, so this is a fresh deployment, not an upgrade.
* **core:** route the shared entry through OTC on the strict FMR trigger
* **core:** MetaVifi no longer exposes cU(id) or oR(id), and ViFiLens no longer exposes the per-field book getters; use books(id).
* **core:** the theta floor is per-VFE, and its bounds are config
* **core:** fold the theta measurement back into the door it serves

* **ayc:** serve the AYC total, silent venues and frozen sum through one view ([02499ff](https://github.com/ViFiLabs/protocol/commit/02499ff94c181025752bf7849a1b2f7a5d3c0c4f))
* **core:** fold the theta measurement back into the door it serves ([1fa2fea](https://github.com/ViFiLabs/protocol/commit/1fa2fea78a5e8694c1cd4e6e3c769a067fa7c7de))
* **core:** quote lambda from ViFiLens ([e9b4e94](https://github.com/ViFiLabs/protocol/commit/e9b4e9423c5f51346b440c252917b3033bafb9cb))
* **core:** read the per-currency books through the lens ([3d21b51](https://github.com/ViFiLabs/protocol/commit/3d21b5146c1df623e087656d586da78a65a49167))


### Features

* **ayc:** add the AYC venue registry ([db66aed](https://github.com/ViFiLabs/protocol/commit/db66aede75a45224a58ab04e64715f3e4d821a47))
* **ayc:** add the staleness bound to the admission row and a price-age reader to the adapters ([2d2d059](https://github.com/ViFiLabs/protocol/commit/2d2d059ecdd6d09c967375ea363ecf244e4043de))
* **ayc:** book no gain on a zero-cap venue ([8b288a7](https://github.com/ViFiLabs/protocol/commit/8b288a72e9c98bff1c954be359e85fab7b02d412)), closes [#113](https://github.com/ViFiLabs/protocol/issues/113)
* **ayc:** close only the doors that strike a vault price while a venue is silent ([fbab800](https://github.com/ViFiLabs/protocol/commit/fbab800d4a7ed02b72d6101c8dc263a8712bd64e))
* **ayc:** close value-out while a venue holds value silently ([8eb69c6](https://github.com/ViFiLabs/protocol/commit/8eb69c6cfe768e7e5fa868e50448fbb83f3f39b7))
* **ayc:** delistAdapter removes a fully unwound venue from the registry ([a1d01de](https://github.com/ViFiLabs/protocol/commit/a1d01de46676b1d75799e83380c05572d2daa2c4))
* **ayc:** give each venue a freeze window that ends on its own ([f225da5](https://github.com/ViFiLabs/protocol/commit/f225da51c3d194fcd875a1748b6d9eba7927de80))
* **ayc:** read every venue through one silent-venue rule ([24184f3](https://github.com/ViFiLabs/protocol/commit/24184f3f3a0865f5be7cdb09d6b95e5f38541fb6))
* **ayc:** step a venue's exposure cap inside a ramp ([d01739c](https://github.com/ViFiLabs/protocol/commit/d01739cffc07efdf7f2e4a4ceeddf7a059c28b13)), closes [#113](https://github.com/ViFiLabs/protocol/issues/113)
* **ayc:** warn when a trusted venue price nears maxAge ([552f404](https://github.com/ViFiLabs/protocol/commit/552f4041c8d0741e2dfc020a54a14bd8d8ac39d0))
* **core:** add the theta breach clock ([5b97b18](https://github.com/ViFiLabs/protocol/commit/5b97b185eebd3c098d245e91c74a82a309f6dfaf)), closes [#276](https://github.com/ViFiLabs/protocol/issues/276)
* **core:** canon's buffer floor, so a deployment cannot empty the float ([8d7fdaa](https://github.com/ViFiLabs/protocol/commit/8d7fdaa2a7075aedb16061a56a6fd82c59cf10e3))
* **core:** nav() as an 18-decimal WAD read ([a61b48e](https://github.com/ViFiLabs/protocol/commit/a61b48ee74d065983edb95352c5aef615f20cc2c))
* **core:** route the shared entry through OTC on the strict FMR trigger ([109a217](https://github.com/ViFiLabs/protocol/commit/109a217d650b0c14403e463702f528e6331d1ec0))
* **core:** the manager purse and the settled NAV ([7f99ab1](https://github.com/ViFiLabs/protocol/commit/7f99ab1f20d2617723fc91b9344555f27d59195f))
* **core:** the Owner collects the manager purse, so vifiUSDC's fees can leave MetaVifi ([8ddc275](https://github.com/ViFiLabs/protocol/commit/8ddc275b90bc8d0c01723b466128a84523ee10c3))
* **core:** the Owner collects the manager purse, so vifiUSDC's fees can leave MetaVifi ([87e8b2b](https://github.com/ViFiLabs/protocol/commit/87e8b2b0bc7178371f215523748c139caf1062e3))
* **core:** the Owner names the purse collection's recipient ([8d2f866](https://github.com/ViFiLabs/protocol/commit/8d2f866a7ef5bafbb5299ed8c896ec7e1c5b2a66))
* **core:** the parked fiat book is backed at every write of Z_F ([8305cb9](https://github.com/ViFiLabs/protocol/commit/8305cb957497cd12b47d0de77642182dadda14b4))
* **core:** the parked fiat book is backed at every write of Z_F ([64566b3](https://github.com/ViFiLabs/protocol/commit/64566b3286aec65a8d620f6989f611470aeb1818))
* **core:** the purse collection reports the friction the float bore ([8897e5e](https://github.com/ViFiLabs/protocol/commit/8897e5e68b59c2cef7e91f410766d4e1cc8960ff))
* **core:** the reserved float, so epochs[E].paid binds ([9f10333](https://github.com/ViFiLabs/protocol/commit/9f10333d4fac6069f238f077c377e99c04f052ae))
* **core:** the senior claim, at the rate the touch locked ([bb7dd5b](https://github.com/ViFiLabs/protocol/commit/bb7dd5b1d158d7eb77a5d44d0c3ef2b7ae340f55))
* **core:** the theta floor is per-VFE, and its bounds are config ([2badb45](https://github.com/ViFiLabs/protocol/commit/2badb4531a7270a83a9c89fc63d56f562244ab0d))
* **core:** VifiKeeper opens every non-swap lock, and MetaVifi holds the vpAMM position directly ([4a2b08f](https://github.com/ViFiLabs/protocol/commit/4a2b08fe08e8d4109ef61bc1f5a017cc0c55f4bc))
* **governance:** deploy on one key, then sweep every role to its holder ([4e098d5](https://github.com/ViFiLabs/protocol/commit/4e098d542b9520043ea8045d5dd31d51c7f1fdfa))
* **governance:** propose the Curator's stepAdapterCap as a Safe batch ([35fa7cf](https://github.com/ViFiLabs/protocol/commit/35fa7cfcf316062753ea21b218e113a0c33ab547))
* **guarantor:** canon's rent accumulator and the Guarantor's claim ([f359aca](https://github.com/ViFiLabs/protocol/commit/f359aca00cee99fa4e1fdfa55d1e9c4e55dcaf34))
* **oracle:** replace Chainlink with the zk oracle ([9dca6f7](https://github.com/ViFiLabs/protocol/commit/9dca6f7c3ed046a2c2893315656fc7ddb7499c6b))
* **oracle:** replace Chainlink with the zk oracle ([72769a8](https://github.com/ViFiLabs/protocol/commit/72769a8765f10b349dc7e6b10a6c947f080e1888))
* **script:** propose the Curator's stepAdapterCap as a Safe batch ([9913bb8](https://github.com/ViFiLabs/protocol/commit/9913bb86b180e0363d1f3908c18ed906f6549c53))
* **ssamm:** Guarantor liquidity through VifiKeeper, keyed to the owner, with the seed at birth and canon's τ exit ([ea607f7](https://github.com/ViFiLabs/protocol/commit/ea607f74f7703e913d32adeb73fb3b096bfca3fa))
* **ssamm:** name the Guarantor's in-kind claim on the book ([2f6ed5e](https://github.com/ViFiLabs/protocol/commit/2f6ed5e7f50114c31a43b587957a24a0a329c7f9))
* **ssamm:** sweep the value no Guarantor share owns ([2803bbc](https://github.com/ViFiLabs/protocol/commit/2803bbc856d68cde1a7f8693e1a7cd9ce2dd7c22))
* **ssamm:** sweep the value no Guarantor share owns ([977e134](https://github.com/ViFiLabs/protocol/commit/977e1341b1f176f9e70223012846df7a1d1439bf))
* **ssamm:** the Issuer and Guarantors consent through Permit2 signatures, not allowances ([565a274](https://github.com/ViFiLabs/protocol/commit/565a2745f5395542506278929661156bac42ea79))
* **vault:** ERC-165 introspection, and name MetaVifi correctly throughout ([f8aaffb](https://github.com/ViFiLabs/protocol/commit/f8aaffbd3a5557c80cc5a0d19b778759388f6ecd))
* **vault:** launch at 25 bps entry and 25 bps exit, so a NAV bracket has a floor on its cost ([6436991](https://github.com/ViFiLabs/protocol/commit/64369914942aefeb8db95119d16918a0009e0f17))
* **vault:** merge vault governance ([#231](https://github.com/ViFiLabs/protocol/issues/231)) ([89f729e](https://github.com/ViFiLabs/protocol/commit/89f729e1e68fd833aba10aa3a79a305318beecdc)), closes [#230](https://github.com/ViFiLabs/protocol/issues/230)
* **vault:** merge vifiUSDC and vault governance ([#204](https://github.com/ViFiLabs/protocol/issues/204)) ([fefc155](https://github.com/ViFiLabs/protocol/commit/fefc155c93e6110ef74f8e9f1f4100d79ad459b9))
* **vault:** replace the rented Yearn strategy with vifiUSDC ([ed5effb](https://github.com/ViFiLabs/protocol/commit/ed5effb4b031bba775a0fa1a20d18bf7486c8fdf))
* **vault:** the Owner sets vifiUSDC's fees and the Curator its epoch timing, through VifiGovernance ([ba01583](https://github.com/ViFiLabs/protocol/commit/ba01583a9ef44428ea4593f34d564b0dc005c2be))
* **vault:** the share ledger, epoch machine and claim path ([33b9a02](https://github.com/ViFiLabs/protocol/commit/33b9a0209611a031cde5327fe1194900e9a09817))
* **vault:** the vifiUSDC event surface and state layout ([cb4a54d](https://github.com/ViFiLabs/protocol/commit/cb4a54d650b08f37b87da325819fc367708dbe81))
* **vfe:** emit Expansion and Contraction from the core ([3dbadca](https://github.com/ViFiLabs/protocol/commit/3dbadca6a98241844bb805799e95cf6b92a2bac4))
* **vfe:** exact-out in closed form through expansion, contraction and the VARQ hook ([b5ae035](https://github.com/ViFiLabs/protocol/commit/b5ae035eb6a952839ebf8e5f97ae3148ed76cd78))
* **vfe:** expose expansion and contraction as a fee-0 v4 pool per currency ([b4cc5a1](https://github.com/ViFiLabs/protocol/commit/b4cc5a1b43d2c82d2b022047db9ff0dd11d4ad4b))
* **vfe:** modular currency onboarding, adding COP ([f74b252](https://github.com/ViFiLabs/protocol/commit/f74b2521a7764203c060f0e1f010e03d5d727a20))
* **vfe:** name both genesis legs from the currency's fiat code ([8432d14](https://github.com/ViFiLabs/protocol/commit/8432d14b3879e37be4dfab963e439e6e3b7a2309))
* **vfe:** permissionless expansion and contraction, paid by callback ([0d2f326](https://github.com/ViFiLabs/protocol/commit/0d2f326c721943642acc99c64f0c8e25a903e8ba))
* **vfe:** register a currency from its config file ([1be90e2](https://github.com/ViFiLabs/protocol/commit/1be90e2feb5223eb8d2d209aeb0e1968d0e58c74))
* **vfe:** remove ViFiRouter ([48a9d42](https://github.com/ViFiLabs/protocol/commit/48a9d425e51f8df984d7179d083a6495017d40ee))
* **vpamm:** only MetaVifi may swap or add depth on the vpAMM ([8209dcb](https://github.com/ViFiLabs/protocol/commit/8209dcb19f8edc108bfe07447de03407b050b143))


### Bug Fixes

* **ayc:** address shottah's review (partial liquidity, unreadable-venue gain) ([29e674a](https://github.com/ViFiLabs/protocol/commit/29e674a8223f4cd9207b7173f0dde90a32c84dae))
* **ayc:** answer the second review of the freeze window ([4cc6a3c](https://github.com/ViFiLabs/protocol/commit/4cc6a3cceaf800e58e074b6eccedda78b1f465ab))
* **ayc:** floor the yield watermark instead of underflowing it ([ff11bbb](https://github.com/ViFiLabs/protocol/commit/ff11bbbff58aea7d78904aa02511ec26af2ec020)), closes [#219](https://github.com/ViFiLabs/protocol/issues/219)
* **ayc:** make a step to zero final ([898f310](https://github.com/ViFiLabs/protocol/commit/898f3104f7a477e05a0b0293529af2041c3d8541)), closes [#113](https://github.com/ViFiLabs/protocol/issues/113)
* **ayc:** pay out a closed venue's excess before it reopens ([a27b8ed](https://github.com/ViFiLabs/protocol/commit/a27b8ed2b8d283d606fa97df0587774e7aeedcad)), closes [#113](https://github.com/ViFiLabs/protocol/issues/113)
* **ayc:** preserve unmarked yield across withdrawals ([86876e0](https://github.com/ViFiLabs/protocol/commit/86876e0e8042d35d14c6ca2c9358c33617aed637))
* **ayc:** refuse deployIdle into a silent venue and reject future price times ([a7f0b39](https://github.com/ViFiLabs/protocol/commit/a7f0b3962bfac0430aa09284325c787c56a0dcff))
* **ayc:** split markYield's setup out to clear the coverage build's stack ([6ff9426](https://github.com/ViFiLabs/protocol/commit/6ff9426fc5627d004b9d35c89961375c1eec9c9c))
* **ayc:** the gain ceiling tracks remaining value, not nominal withdrawals ([dfe97ea](https://github.com/ViFiLabs/protocol/commit/dfe97eab8934a27802104c583166640701082def)), closes [#257](https://github.com/ViFiLabs/protocol/issues/257)
* **ayc:** zero the watermark of a venue that a pull empties ([fd631df](https://github.com/ViFiLabs/protocol/commit/fd631df32418cb880b04a3d1ee5f732c2b492735))
* **core:** a swap in an earlier lock of the same transaction cannot move a theta read ([fffcf2b](https://github.com/ViFiLabs/protocol/commit/fffcf2bc0a8fe35d216ad6f2316827c81ae7a5a6)), closes [#234](https://github.com/ViFiLabs/protocol/issues/234)
* **core:** a theta read cannot follow a swap that moved it ([00838a4](https://github.com/ViFiLabs/protocol/commit/00838a4d8b816c2ecc0266b9a9f6317dbe45de52))
* **core:** assert the R location against an X_R ledger, not a PoolManager balance ([0b99103](https://github.com/ViFiLabs/protocol/commit/0b9910303674b7eb575d804da5e786f7308d9fcd))
* **core:** assert the R location against an X_R ledger, not a PoolManager balance ([66aea49](https://github.com/ViFiLabs/protocol/commit/66aea49bfd96aa352f2ad2279bf866deb0dd33b4)), closes [#179](https://github.com/ViFiLabs/protocol/issues/179)
* **core:** bind VifiKeeper by address, not by a role the Admin controls ([a2841cb](https://github.com/ViFiLabs/protocol/commit/a2841cbd01f5a55d7c9ae2f9f3ab6bdf2fa3b6f6))
* **core:** check the fiat location before the termination cancellation ([a66cfc8](https://github.com/ViFiLabs/protocol/commit/a66cfc83ec0217d4fa3aaf96577094c9f798e0bf))
* **core:** close and cure on the theta breach clock ([8e74208](https://github.com/ViFiLabs/protocol/commit/8e74208523ecda46c86ab8f2d49f67626186aa1e))
* **core:** close and cure on the theta breach clock ([3965f32](https://github.com/ViFiLabs/protocol/commit/3965f320ba8d2041198109330023be5ff9d5dd73)), closes [#276](https://github.com/ViFiLabs/protocol/issues/276)
* **core:** compile coverage and fit MetaVifi under EIP-170 ([5a0e58f](https://github.com/ViFiLabs/protocol/commit/5a0e58fe3d3942991286276fac54c82122aa53ee))
* **core:** compile coverage without viaIR ([c44f14b](https://github.com/ViFiLabs/protocol/commit/c44f14bd5177e49a9addad07788d131c80f3d72d))
* **core:** count the purse and the reserved float in the gain's booked total ([57f226a](https://github.com/ViFiLabs/protocol/commit/57f226ac308771a31334c73c08a0574fc1358a1d))
* **core:** fit MetaVifi under EIP-170 ([1d67ca1](https://github.com/ViFiLabs/protocol/commit/1d67ca1e0fcebe3df236d4c790ea97fb7984bd0c))
* **core:** guard every balance-moving door against the pay-in callback ([db90dc0](https://github.com/ViFiLabs/protocol/commit/db90dc0c16ecc6d3aaf174ff021587eb67dfbe27))
* **core:** keep the cure hold across a zero-length dip ([4cc9c6a](https://github.com/ViFiLabs/protocol/commit/4cc9c6afa6b2c5ed0a36cbde63302eb47a1897b5))
* **core:** make deploy-vifi call DeployVifi.run with one argument ([6b954ae](https://github.com/ViFiLabs/protocol/commit/6b954aeb69188956c67f37e6ce92f23b74886181))
* **core:** OTC floors bound only the book a fill drains ([c3d1d2f](https://github.com/ViFiLabs/protocol/commit/c3d1d2fef4163baa4ed356a26a59f96abe5ffc66))
* **core:** out-of-line the vault gate and read the float views through ViFiLens, to fit EIP-170 ([a89336e](https://github.com/ViFiLabs/protocol/commit/a89336eee08d1b51e2f848bc26343fa9e7b48c6b))
* **core:** refuse the theta door a read taken inside a v4 lock ([50f67aa](https://github.com/ViFiLabs/protocol/commit/50f67aadd1a227680f32980e9be4a4e91d2dcabb))
* **core:** release the Vault's share at the touch, not claim by claim ([b17191b](https://github.com/ViFiLabs/protocol/commit/b17191b69a72915de1e73fc6392fa133b21e4da7))
* **core:** release the Vault's share of a closed currency at the touch ([1c9e44a](https://github.com/ViFiLabs/protocol/commit/1c9e44a16bb5281b1d46d30c43da1010cd0a2d3c))
* **core:** resolve PR 262 conflicts with main ([24bc1cc](https://github.com/ViFiLabs/protocol/commit/24bc1cc8a5b04e454fb53eb3ea89c7e6fa7ecfbb))
* **core:** restore the terminated skip in the loss ladder ([95b95e7](https://github.com/ViFiLabs/protocol/commit/95b95e79f4afb2d103f7928b1eeba6ee21df4e13))
* **core:** restore the terminated skip in the loss ladder ([b026d2f](https://github.com/ViFiLabs/protocol/commit/b026d2f4ceb73124db2bca3e1ba13b9aa38c3235)), closes [#190](https://github.com/ViFiLabs/protocol/issues/190)
* **core:** solve the exit quadratic on the vpAMM's virtual reserves ([ff3e655](https://github.com/ViFiLabs/protocol/commit/ff3e655ff3710a9638825eeeb5dd5675750c0652))
* **core:** solve the exit quadratic on the vpAMM's virtual reserves ([d4480bc](https://github.com/ViFiLabs/protocol/commit/d4480bca5aa7974e802a6a1241b45b1f7debc9b3))
* **core:** the Issuer funds the 10% USDC leg of genesis ([522bd04](https://github.com/ViFiLabs/protocol/commit/522bd048822efa2a5ec24454632ca0c8e9b8333c))
* **core:** the Issuer funds the 10% USDC leg of genesis ([02a9a89](https://github.com/ViFiLabs/protocol/commit/02a9a89b46d46cb62e9512cdfbfca4e4e97407a0))
* **core:** the keeper doors carry the shared nonReentrant guard ([1e1fa99](https://github.com/ViFiLabs/protocol/commit/1e1fa99bcb19fea0fde0210e5bfe9fe8afc01c9f))
* **core:** the lens answers for a closed currency by name ([001ed2a](https://github.com/ViFiLabs/protocol/commit/001ed2a536e906169222f8f11ecd1742b5bb2dff))
* **core:** the stage-3 raise lowers the AYC watermark by what it realized ([9f1d4bc](https://github.com/ViFiLabs/protocol/commit/9f1d4bc19891fc09acb3d744397393fef53db1ff))
* **core:** the stage-3 raise lowers the AYC watermark by what it realized ([546a298](https://github.com/ViFiLabs/protocol/commit/546a2982e9a976cf5e307e750f70df4a7007f6b9))
* **core:** the vault seams refuse from inside a core door ([5e5f5c4](https://github.com/ViFiLabs/protocol/commit/5e5f5c4a03cb2cf76838a105708ac1a0acc43559))
* **core:** use fiat-backed parked depth before pool pulls ([5645d26](https://github.com/ViFiLabs/protocol/commit/5645d269f3717019831aaf69a9e95ca689d84d20))
* **deploy:** drop the dead prepare-currency alias, fix delayed-batch reruns ([ce5ddd6](https://github.com/ViFiLabs/protocol/commit/ce5ddd67b1862f1c68dd4ba98a8e7c9b548a3334))
* **deploy:** make deploy-vifi call DeployVifi.run with one argument ([6dcc50c](https://github.com/ViFiLabs/protocol/commit/6dcc50c9c3291f7db94c82c90bca32363fdb7ab6))
* **deploy:** make the CREATE2 front-run reuse actually reachable ([9fc96dd](https://github.com/ViFiLabs/protocol/commit/9fc96dd54cd2dc0c5cad3aeb73e1b89c832eed77))
* **governance:** archive each currency's hook deployment broadcast record ([d988e43](https://github.com/ViFiLabs/protocol/commit/d988e4357f5d5c1462cc35b9669a86b674cf322d))
* **governance:** bound the vpAMM fee and tick-spacing casts with SafeCast ([a8b2413](https://github.com/ViFiLabs/protocol/commit/a8b2413e3e7b611e275c30e970a13a1705da8ab4))
* **governance:** deploy-tooling hardening found in [#244](https://github.com/ViFiLabs/protocol/issues/244) review ([dbe9a3b](https://github.com/ViFiLabs/protocol/commit/dbe9a3bc9ef79794cb304f4eac4f0c41427fdf6a))
* **governance:** genesis at any Curator delay, mint only on mock chains, and keep simulate batches apart ([1f41012](https://github.com/ViFiLabs/protocol/commit/1f4101295656a099ca35bc5db041e92d1c9630cd))
* **governance:** move the float strategy's Yearn roles off the deploy key ([519b0b2](https://github.com/ViFiLabs/protocol/commit/519b0b2853f3d71ec52807a757d764f9f9766741))
* **governance:** read CURATOR_ROLE before pranking the grant, not inside it ([88be283](https://github.com/ViFiLabs/protocol/commit/88be283537671952952a9417e84f466eb8fc5f50))
* **governance:** reuse an existing CREATE2 deploy instead of reverting on a front-run ([d7aae77](https://github.com/ViFiLabs/protocol/commit/d7aae77736abac5cae86afcd8bb29edaf956336e))
* **governance:** verify a proposed hook's CREATE2 address instead of its self-reported settings ([51ed396](https://github.com/ViFiLabs/protocol/commit/51ed396cdd382eecf50334c1db70ea9409766fab))
* **guarantor:** divide rent by live shares so the dead row strands nothing ([d5f2bea](https://github.com/ViFiLabs/protocol/commit/d5f2bea1f32d7c31c0d5f10673a52dead3af0c04))
* **guarantor:** fold beta to alpha once only the locked row remains ([d2a9e95](https://github.com/ViFiLabs/protocol/commit/d2a9e950df15262308a538fe2cbcc21cb162fe10))
* **guarantor:** the Guarantor doors admit only the bound keeper ([9d2447b](https://github.com/ViFiLabs/protocol/commit/9d2447b8fcbc3242aad74c800547d0378ee01918))
* **oracle:** accept the Reclaim verifier's answer, and bind fixed feeder requests ([4ae1e1f](https://github.com/ViFiLabs/protocol/commit/4ae1e1fbd9b27cdf0063388af9851a4c987340ce))
* **otc:** stand aside while the rate is stale ([749df9c](https://github.com/ViFiLabs/protocol/commit/749df9c55997b64f604708c676c60d158c4427cc))
* refuse a USDC rwaFiat leg in the Issuer approval and the proposal check ([a7d2ecf](https://github.com/ViFiLabs/protocol/commit/a7d2ecf2dd55f5787c4255cac7c9d9dffb6a3712))
* **scripts:** check the Issuer's seed permit signature as Permit2 does ([7dbf413](https://github.com/ViFiLabs/protocol/commit/7dbf4130aa732584efdcbce7acea98f2cc866da9))
* **scripts:** let a Safe Issuer approve Permit2 and get its permit digest without a keystore ([eb8ccb9](https://github.com/ViFiLabs/protocol/commit/eb8ccb984a4a6486d609df95a5162e3858d45d9d))
* **snapshots:** recalibrate UniversalRouterTest gas to CodeBuild's measurement ([9f5170b](https://github.com/ViFiLabs/protocol/commit/9f5170b80fb4ad27a859a8805a5b0c06bd1f5098))
* **ssamm:** bind the hook only from the address that initialized its pool ([76f1636](https://github.com/ViFiLabs/protocol/commit/76f1636fa9fba7d42da07f184c7bd3125153e54b))
* **ssamm:** derive the Issuer's seed permit nonce from the keeper as well ([e3a9e68](https://github.com/ViFiLabs/protocol/commit/e3a9e6868a7dadb053dc102c2b8ce6c43a33d0ed))
* **ssamm:** make the rounding-weaponization suite compile, pass, and prove real claims ([5675c49](https://github.com/ViFiLabs/protocol/commit/5675c49bb023daed366403b8eb3e1e3a5a56ba27))
* **ssamm:** settle an exact-in swap that prices to nothing ([2751acc](https://github.com/ViFiLabs/protocol/commit/2751acc977f20a8a8755636a99364338ab142e93))
* **ssamm:** settle an exact-in swap that prices to nothing ([182ab69](https://github.com/ViFiLabs/protocol/commit/182ab698a5d6f77d406841875b0e9d0bd1328a8c)), closes [#101](https://github.com/ViFiLabs/protocol/issues/101)
* **ssamm:** surface handler assertion failures in the invariant harness ([916577b](https://github.com/ViFiLabs/protocol/commit/916577bd6e7cca566b7a78c61cfd24555b9eb999))
* **ssamm:** the Issuer signs the genesis rate in its seed permit witness ([cafa40e](https://github.com/ViFiLabs/protocol/commit/cafa40e897c5bf4eb7179b635482e27f212bb62f))
* **test:** drop the flaky UniversalRouterTest gas snapshots ([199ebe1](https://github.com/ViFiLabs/protocol/commit/199ebe17dcc23e144bdff62962aacb5ded927907))
* **test:** resolve stack-too-deep under forge coverage's no-viaIR build ([5451779](https://github.com/ViFiLabs/protocol/commit/5451779849038dc6cc225b3e49f0aef981d0a617))
* **test:** tolerate ssAMMMath.d's own re-solve noise in the D-never-falls check ([9a391f1](https://github.com/ViFiLabs/protocol/commit/9a391f155ed2fec0880fee3e8f52bf938a10e4f3))
* **vault:** address PR 204 review findings ([3b0cc5c](https://github.com/ViFiLabs/protocol/commit/3b0cc5caf90fd44cd88fcb593a5cbdf4028b69cb))
* **vault:** apply the 2026-10-06 rulings on top of the review fixes ([dd92165](https://github.com/ViFiLabs/protocol/commit/dd9216582a604048e400c51f906bc1fe769b30db))
* **vault:** complete PR 204 review corrections ([0275d9a](https://github.com/ViFiLabs/protocol/commit/0275d9adfb07e321ad3e6a0c549f713db119c046))
* **vault:** deficit deposits, fee-free funding, and the time fees ([79b7d8c](https://github.com/ViFiLabs/protocol/commit/79b7d8c98917fb908f6848f71f402c74bcb8df58))
* **vault:** every deposit and strike marks first ([ac00df0](https://github.com/ViFiLabs/protocol/commit/ac00df0c63e69d3112786652920be926cdfeee30))
* **vault:** fees queue behind the redeemers, so an exit fee never blocks a strike ([1a28668](https://github.com/ViFiLabs/protocol/commit/1a2866810f9139f065332f68b8ae6d787cdd120f))
* **vault:** price shares only on settled, fully marked states ([cdd99d0](https://github.com/ViFiLabs/protocol/commit/cdd99d015ce4919208cfa2cd133ef6ce44965b3f))
* **vault:** read MetaVifi's pause deadline, since isPaused left for the lens ([ada8b2b](https://github.com/ViFiLabs/protocol/commit/ada8b2bf3a5f5b12b86776428c8b84dab97ca932))
* **vfe:** a breached OTC floor falls through ([43cd1a2](https://github.com/ViFiLabs/protocol/commit/43cd1a23e5024a49f05b64605276d55da2bd4044))
* **vfe:** expansion and contraction require an open PoolManager lock ([c216e3b](https://github.com/ViFiLabs/protocol/commit/c216e3bef575d0090bee8dc91ef33bbc3ca1e1a9))
* **vfe:** fit expansion into the optimizer-off coverage build ([1c50877](https://github.com/ViFiLabs/protocol/commit/1c50877bcebd1167c1c314128270ec67bbd0dc55))
* **vfe:** name the revert for type(int256).min ([3804899](https://github.com/ViFiLabs/protocol/commit/3804899041d6822b9fcab3ce18c06b89a3360704))
* **vfe:** round the gamma fee up on every exact-in path ([6442490](https://github.com/ViFiLabs/protocol/commit/6442490e8cceb52272c3280f7c47d29004a9f0a3))
* **vfe:** round the gamma fee up on every exact-in path ([4dfce47](https://github.com/ViFiLabs/protocol/commit/4dfce47451f500c7b2bf773832e29ec9c1cfc5de)), closes [#101](https://github.com/ViFiLabs/protocol/issues/101)
* wire the signed-cast regression tripwire forge lint already had ([71fd6d7](https://github.com/ViFiLabs/protocol/commit/71fd6d79fdbd0319c4976e5bae4bd9b614b1c071))


### Performance

* **ayc:** find an emptied venue without calling it again ([2da8efe](https://github.com/ViFiLabs/protocol/commit/2da8efe20aeedeb5a4562e51da1dbdadcdd6e0d9))
* **ssamm:** pack the hook's reserves and decimal scales ([e7c714d](https://github.com/ViFiLabs/protocol/commit/e7c714d99c676521eabcc39ddd66c55725e5e541))
* **ssamm:** pack the hook's reserves and decimal scales into two slots ([f1d504e](https://github.com/ViFiLabs/protocol/commit/f1d504e47baceae736e46b05082bddb20bc6e108))
* **ssamm:** square the y iterate with a plain multiply ([8481ddd](https://github.com/ViFiLabs/protocol/commit/8481ddd5ac6bdbd17f079563bd4dc097ae4b82fc))


### Reverts

* **vault:** back out the settled NAV, and name the core surface correctly ([0f038f4](https://github.com/ViFiLabs/protocol/commit/0f038f4d8cbcb7ca0ae8715f62659262238e58ba))

## 0.1.0 (2026-09-18)


### ⚠ BREAKING CHANGES

* **core:** rename the `core` identifier to `metaVifi`
* **ayc:** delete the deprecated `YieldImpairment` error

* **ayc:** delete the deprecated `YieldImpairment` error ([fd865ca](https://github.com/ViFiLabs/protocol/commit/fd865cae43d9ccd6d59399418576668e45c370bf))
* **core:** rename the `core` identifier to `metaVifi` ([2b0c9cc](https://github.com/ViFiLabs/protocol/commit/2b0c9cc9b2ef179cb10760ebadeae12edf3076b5))


### Features

* addLiquidity credits a named recipient ([da2ba61](https://github.com/ViFiLabs/protocol/commit/da2ba61e4d7ca42221fd03e208d99262c391bba1))
* **ayc:** add a generic ERC-4626 venue and default to Morpho ([49f3d1d](https://github.com/ViFiLabs/protocol/commit/49f3d1d2bea020f26a680985a688aad52a0d7a84))
* **ayc:** enrol the Morpho venue in 02_EnrollAYC ([b29839f](https://github.com/ViFiLabs/protocol/commit/b29839fa062fc0a925c260029079362f8cd68b01))
* **ayc:** make the venue adapter and its scripts chain-aware ([53a872c](https://github.com/ViFiLabs/protocol/commit/53a872c644c67755c39b8c6c1f1ccf51d9f571d0))
* **ayc:** stage 1, slack absorbs the mark ([6a7a4e2](https://github.com/ViFiLabs/protocol/commit/6a7a4e2edc65c04dd942ed96e480cf5ec1d136cd))
* **ayc:** stage 2, the vault claim absorbs ([c10ddb4](https://github.com/ViFiLabs/protocol/commit/c10ddb4c8fe3be3305db125f78ff1290b15f8b1a))
* **ayc:** stage 3a, forced realization across all VFEs ([1f3d75d](https://github.com/ViFiLabs/protocol/commit/1f3d75dac1ad4a742976f3d605a5758c37d56972))
* **ayc:** stage 3a, realize depth pro-rata ([b3a30ad](https://github.com/ViFiLabs/protocol/commit/b3a30ad30b4013d53556c15cb6db045ff0925559))
* **ayc:** stage 3a, realize depth pro-rata ([8405af0](https://github.com/ViFiLabs/protocol/commit/8405af01e9a657322e12303008122b34fbc46f94))
* **ayc:** the DepthToHub internal edge, partial to unblock the mark ([2247505](https://github.com/ViFiLabs/protocol/commit/224750507bf9d4603ce7e707b354e521bf5fdebd))
* **ayc:** the mainnet sUSDS adapter, split out of [#103](https://github.com/ViFiLabs/protocol/issues/103) ([98bb66b](https://github.com/ViFiLabs/protocol/commit/98bb66b135acb63cee80b0ca341b2207e7b11be9))
* **ayc:** the mainnet sUSDS adapter, split out of [#103](https://github.com/ViFiLabs/protocol/issues/103) ([54a4321](https://github.com/ViFiLabs/protocol/commit/54a43211e17e0d0db3de871097e16f2475d39ea1))
* **ayc:** the signed mark and the DepthToHub edge it needs ([dc65b47](https://github.com/ViFiLabs/protocol/commit/dc65b472322de631aa7db19a59ebfb1c7d4a565a))
* **ayc:** the signed mark, both directions on one entry ([0622342](https://github.com/ViFiLabs/protocol/commit/0622342110c6db3f29df5d55253ea57e1854bda9))
* **ayc:** two ceilings on the mark's gain, and the book advances by what books ([b87020f](https://github.com/ViFiLabs/protocol/commit/b87020f2a7e3d6f9a69d070bdf1663f0001ba63a))
* contract_, canon's P2 exit ([bcf282b](https://github.com/ViFiLabs/protocol/commit/bcf282b71959b04ba774f9cdce3c18fe65951f01))
* core split against the Chainlink NGN rate ([fc2b1c3](https://github.com/ViFiLabs/protocol/commit/fc2b1c3122ecf89b563387dad3355a2708073a44))
* **core:** action codes and plan encoding ([3487c4f](https://github.com/ViFiLabs/protocol/commit/3487c4fd151f5e6d414ef5a72906e50b9d56379d))
* **core:** add the onlyWhenUnlocked session-interior gate ([29575a4](https://github.com/ViFiLabs/protocol/commit/29575a4e296234e745d3ed153c788befd3ca45e1))
* **core:** bind USDC at construction ([59bf7de](https://github.com/ViFiLabs/protocol/commit/59bf7dea377097a9640fbb66b17b8ba092f72bce))
* **core:** central event surface ([639c1c5](https://github.com/ViFiLabs/protocol/commit/639c1c57bcdaa5c7a89d1f878dd618b6dca1ad6c))
* **core:** central event surface ([df496f4](https://github.com/ViFiLabs/protocol/commit/df496f49438588937e1093112f2dad634d3a59b4))
* **core:** decimal domain conversions with protocol-favoring rounding ([3c5aa16](https://github.com/ViFiLabs/protocol/commit/3c5aa160e0c1ba2e7c0f66de2777f562d89e64fa))
* **core:** decimal domain conversions with protocol-favoring rounding ([fcf4fe4](https://github.com/ViFiLabs/protocol/commit/fcf4fe40f27ee27b4ccd67d89391294dffe710d7))
* **core:** declare unlock on IViFiCore ([f6808e0](https://github.com/ViFiLabs/protocol/commit/f6808e00b7d7ec2467487ecf0686a4d8953c2c55))
* **core:** delta clearing per asset class ([2936d88](https://github.com/ViFiLabs/protocol/commit/2936d88613be6dc2d51231affed401021b86fbfb))
* **core:** delta clearing per asset class ([8a4f64a](https://github.com/ViFiLabs/protocol/commit/8a4f64a7cc9a047aba081ef68a22e88b07024435))
* **core:** delta slot derivation over full 256-bit keys ([2764a7d](https://github.com/ViFiLabs/protocol/commit/2764a7dfe46ad79f3efbaed6bc4d7c15b960b79e))
* **core:** erc-7201 namespaced storage layout ([b089851](https://github.com/ViFiLabs/protocol/commit/b089851323eb4d0b099d2cee0432164bbf3b542b))
* **core:** erc-7201 namespaced storage layout ([0f15401](https://github.com/ViFiLabs/protocol/commit/0f15401d48774cc190e6fb52ce3bfe07eb91f4f1))
* **core:** extsload over the published storage layout ([25e65e1](https://github.com/ViFiLabs/protocol/commit/25e65e150fb08e339b525b1794df9a158d37a1a5))
* **core:** extsload over the published storage layout ([cb78647](https://github.com/ViFiLabs/protocol/commit/cb78647fe05a129e29b71063329e42d036cd3d50))
* **core:** exttload joins the core interface ([d798835](https://github.com/ViFiLabs/protocol/commit/d79883564df4359aaba60ed9fc2c43b7f9b6cc40))
* **core:** fixes [#26](https://github.com/ViFiLabs/protocol/issues/26) - delta slot derivation over full 256-bit keys ([68f0f56](https://github.com/ViFiLabs/protocol/commit/68f0f567f6197d0db6c63d4dc5f44bba83a452cc))
* **core:** gamma as P2's terminal skim ([fe3c894](https://github.com/ViFiLabs/protocol/commit/fe3c8947bb517057e084162d3433a505db89942b))
* **core:** gamma on entry, split alpha/beta ([81e63b5](https://github.com/ViFiLabs/protocol/commit/81e63b50cc1b699bb5123b10f06a2f6279f48c66))
* **core:** lens decodes the sequential balance-table regime ([11ad002](https://github.com/ViFiLabs/protocol/commit/11ad0027b7c3fc3b91a4425bbef6fbfc90bdb7cf))
* **core:** lens exttload read of live deltas ([99097c6](https://github.com/ViFiLabs/protocol/commit/99097c64c161473c377eff5c97d1ab7f1c505945))
* **core:** lens supply views over the 7201 namespace ([5e3792f](https://github.com/ViFiLabs/protocol/commit/5e3792f63472e9d6ef0f17241181abe782c2f9cc))
* **core:** library extraction and the Base mainnet deployment sequence ([e4ea991](https://github.com/ViFiLabs/protocol/commit/e4ea99106708f2acb884c5c89bfc746672096a71))
* **core:** nav() with a pinned return unit ([8323fc7](https://github.com/ViFiLabs/protocol/commit/8323fc7944647740e2f87fc51e17a48c1921ebfc))
* **core:** nav() with a pinned return unit ([62551f0](https://github.com/ViFiLabs/protocol/commit/62551f0ad4911ca7d32eb523147b5e7af612595a))
* **core:** quote mode over the execution path ([0d1bfa2](https://github.com/ViFiLabs/protocol/commit/0d1bfa2fcaa3dc839ad138bedd53b65a58c2d244))
* **core:** refuse fees on the downstream AMMs ([60f5736](https://github.com/ViFiLabs/protocol/commit/60f57365ca1bbd7e1a808b0510939191ad68f38b))
* **core:** route expansion through the core wrapper ([271c9f1](https://github.com/ViFiLabs/protocol/commit/271c9f13e1a85908ad310e31147914f580d3f11f))
* **core:** sequential-regime balance-slot derivation in CoreSlots ([5162ba1](https://github.com/ViFiLabs/protocol/commit/5162ba10b0a28cc0ff48f234b7c32691f1bf7f2a))
* **core:** split the core into its five internal libraries ([6d4afbe](https://github.com/ViFiLabs/protocol/commit/6d4afbe4979598b6dd08ff549d3f2ff38f01ab8e))
* **core:** split the core into its five internal libraries ([d8c2de1](https://github.com/ViFiLabs/protocol/commit/d8c2de19bf30831307c939331008e67ae96c0862))
* **core:** split the core into its five internal libraries ([9d3a7b2](https://github.com/ViFiLabs/protocol/commit/9d3a7b2aee7c0916b06d5d883742715b10dbe6dc))
* **core:** split the sUSDS adapter by how the asset prices itself ([e0d0278](https://github.com/ViFiLabs/protocol/commit/e0d0278688cbedbe7a11c477ffe6713d233e7df5))
* **core:** the action engine ([08bce5b](https://github.com/ViFiLabs/protocol/commit/08bce5bead341338029be6aa71dd63f5d818f5dc))
* **core:** the AYC adapter read, its containment, and the adapter registry ([439d1db](https://github.com/ViFiLabs/protocol/commit/439d1dbc0e0f61b3a4d1bdfd5875f5efa034451f))
* **core:** the AYC adapter read, its containment, and the registry it needs ([a3012d2](https://github.com/ViFiLabs/protocol/commit/a3012d2bacc1d8e99f27347980fd5b6b79fa04d7))
* **core:** the contraction settlement wrapper ([58df810](https://github.com/ViFiLabs/protocol/commit/58df81034b301ef74208fa3c36745a3b77db7cb3))
* **core:** the expansion settlement wrapper ([6035af0](https://github.com/ViFiLabs/protocol/commit/6035af078f26adbef214aef071339022fe51a991))
* **core:** the lock lifecycle with settled-close enforcement ([8250742](https://github.com/ViFiLabs/protocol/commit/8250742ada58ee132d565f5eec11f69b30169d74))
* **core:** the lock lifecycle with settled-close enforcement ([e93bae3](https://github.com/ViFiLabs/protocol/commit/e93bae30542e634b42b3167c236a38520605f01d))
* **core:** the router's callback guard and shared storage ([7f08478](https://github.com/ViFiLabs/protocol/commit/7f084781e99f7f85d9515a8695234e848e2d1879))
* **core:** the settlement resolver ([441954f](https://github.com/ViFiLabs/protocol/commit/441954f06cd9cdff2b9931f5db9a1bda194a106f))
* **core:** the standing conservation identities at the checkpoint ([f91ce82](https://github.com/ViFiLabs/protocol/commit/f91ce82e763490a242f3733100289cccc1dae574))
* **core:** the standing conservation identities at the checkpoint ([75d62b8](https://github.com/ViFiLabs/protocol/commit/75d62b8a0ce357f5a69356a05d6452938a7c84df))
* **core:** vent, the P5 row, and the one ceiling that fires it ([b824cf0](https://github.com/ViFiLabs/protocol/commit/b824cf0d187a7be9c7a3119cd783800954c11f4d))
* **core:** VFE supply-tree offsets in CoreSlots ([65daafe](https://github.com/ViFiLabs/protocol/commit/65daafe18e975cc252e28d714254716e827ae05d))
* **core:** vfiat erc-6909 balance table ([41c7c89](https://github.com/ViFiLabs/protocol/commit/41c7c8985603095b1950b579469b26358efe2882))
* **core:** vfiat erc-6909 balance table ([442e541](https://github.com/ViFiLabs/protocol/commit/442e541607eaf338afa9f79c2662a71966cf64c6))
* **core:** ViFiLens deployment arm, script, and targets ([133007a](https://github.com/ViFiLabs/protocol/commit/133007a69cad1945510516ffc4af8b0063794594))
* **core:** ViFiLens over the published storage layout ([3d0d38f](https://github.com/ViFiLabs/protocol/commit/3d0d38f73d646fdaef5cfc9eda9f588982a2859c))
* **core:** ViFiLens skeleton over the published root ([f66264a](https://github.com/ViFiLabs/protocol/commit/f66264a4625df1d6331440bcb367219d8a1db604))
* **core:** ViFiRouter and its primitive dispatch arms ([efee3db](https://github.com/ViFiLabs/protocol/commit/efee3db33ef5fd7b7c275ee1c9553aaae69fe6fd))
* **core:** ViFiRouter, merged router and quoter ([4eb3d2c](https://github.com/ViFiLabs/protocol/commit/4eb3d2c6455487a13423ef18535fcd38241cf1e3))
* createCurrency opens the ssAMM on Uniswap v4 ([eca5a72](https://github.com/ViFiLabs/protocol/commit/eca5a72389550abe4e1a56d73f662c5f0a39e19c))
* createCurrency, seeding the vpAMM at the parallel price ([9b427ca](https://github.com/ViFiLabs/protocol/commit/9b427ca7a2db1914007713f9a9724ea03dc324f8))
* Definition 10 as pure arithmetic, checked against canon's example ([2c8ab30](https://github.com/ViFiLabs/protocol/commit/2c8ab305f789e109356ed978610850df7cda3246))
* Definition 7's optimal redemption root ([517fefd](https://github.com/ViFiLabs/protocol/commit/517fefd2223e55cd03385dbb97777d5f8a4de47c))
* deploy and bind the router ([8dddfa6](https://github.com/ViFiLabs/protocol/commit/8dddfa6332703c9d75232bf1f8c392f17a95a5b6))
* deploy the linked-library core and scaffold the rest of the sequence ([a1a4e14](https://github.com/ViFiLabs/protocol/commit/a1a4e14a0516fe39995912522c880d413463897f))
* deploy the rented stack to Base Sepolia ([194d881](https://github.com/ViFiLabs/protocol/commit/194d8815239fc6cccdba4f0c13d15804d659cf82))
* expand, canon's P1 entry ([2ecb429](https://github.com/ViFiLabs/protocol/commit/2ecb429db0e0dd068276e90fdcbc33f820cf50d5))
* float strategy with a draw ceiling the vault cannot cross ([810f552](https://github.com/ViFiLabs/protocol/commit/810f552ee28258c2c6f6594e519ecead7283f608))
* FT and RT, core-gated mint and burn ([2d0f0e8](https://github.com/ViFiLabs/protocol/commit/2d0f0e83ddaa0263ca4c0bd5b4a48082bf57fa1c))
* gate initializePool behind the deployer-bound factory ([501b5af](https://github.com/ViFiLabs/protocol/commit/501b5af4aaa6d9aca3c959e1cf2ebcdb7fe770ab))
* I2, the funding budget and its split ([562aee1](https://github.com/ViFiLabs/protocol/commit/562aee1e087a6d3b63ea1bddc1602806a32eef7f))
* lock minimum liquidity on the ssAMM's first deposit ([932287c](https://github.com/ViFiLabs/protocol/commit/932287c02c7094319235f47730a281bf12009e0c))
* mint the testnet escrow asset so the float carries the mainnet provision ([8897c80](https://github.com/ViFiLabs/protocol/commit/8897c80117c8e83920889febb9d39ede5f1552b7))
* nav() enumerates the currency registry ([9ed835e](https://github.com/ViFiLabs/protocol/commit/9ed835e29f8030e5f2d3b2501e411ace78842e3e))
* navL books the L-book, and the L-book alone ([a3742fd](https://github.com/ViFiLabs/protocol/commit/a3742fd26ac04a6e15c3519262ca58a9579ff283))
* open and seed the vpAMM pool, book NAV_LP at the live price ([59b1697](https://github.com/ViFiLabs/protocol/commit/59b16972557c13eb6c9506b910b0dbec3e075369))
* open the ssAMM pool and seed it from the Issuer at genesis ([45e4e18](https://github.com/ViFiLabs/protocol/commit/45e4e1822ea2042daef92385f34fcccbcd767bec))
* **oracle:** poke primitive with hold-last and staleness degradation ([320872c](https://github.com/ViFiLabs/protocol/commit/320872cda67fd11f111a5644e6d807fea74319ab))
* **oracle:** the poke primitive, hold-last and the staleness degrade ([173dca1](https://github.com/ViFiLabs/protocol/commit/173dca13478030808d53d9676e997e4ffeec7df3))
* P5 and P6, the hub &lt;-&gt; headroom passages ([c50d2c0](https://github.com/ViFiLabs/protocol/commit/c50d2c00d5c934fc8a409645719cfcc90e29a4c9))
* P7 and P8, the hub &lt;-&gt; pool depth passages ([5871937](https://github.com/ViFiLabs/protocol/commit/5871937b08bf48ed9864e886594a009da2a04597))
* recognize AYC yield as headroom ([2ce010c](https://github.com/ViFiLabs/protocol/commit/2ce010cdfc2bc0b7a01c0cba4ff196dd25ef15ae))
* registerCurrency pins every field of the ssAMM key ([bd41384](https://github.com/ViFiLabs/protocol/commit/bd41384b69024151071c8c30e3e73c8197aa1e4f))
* resolve the rented addresses per chain ([bd40831](https://github.com/ViFiLabs/protocol/commit/bd40831295931366911ed57752da0213a8f1547a))
* scaffold foundry project ([daf992d](https://github.com/ViFiLabs/protocol/commit/daf992d5a669d2a8d3845cb06696aec7984595c1))
* scaffold the Foundry project and land ViFiCore ([383293e](https://github.com/ViFiLabs/protocol/commit/383293e182af98c092539d51f3ac06c524fec564))
* seedCurrency funds the G-book through the hook ([b273b88](https://github.com/ViFiLabs/protocol/commit/b273b88588ee933141e4caaa8e209cdb4a04f7ec))
* seedCurrency, the Issuer's genesis Guarantor leg ([c9e0a8a](https://github.com/ViFiLabs/protocol/commit/c9e0a8a7c5ea657a73087b07819c42df6f57de2c))
* **ssamm:** createCurrency takes a caller-mined hook ([5abbb52](https://github.com/ViFiLabs/protocol/commit/5abbb526c12c8f4469eb3264e1fc25af8d30d9c2))
* **ssamm:** stable swap with an all-zero protocol row ([858a9b8](https://github.com/ViFiLabs/protocol/commit/858a9b896fd391d8731ef702ad598be69c173798))
* **ssamm:** stable swap with an all-zero protocol row ([b0cdea5](https://github.com/ViFiLabs/protocol/commit/b0cdea5c6067f78e1f356bfc65005a1e6583b5c0))
* **ssamm:** the Guarantor join and its shared opening ([bb2e811](https://github.com/ViFiLabs/protocol/commit/bb2e8114b3b23016dbe6c0f971b953e2825e07e4))
* **ssamm:** the Guarantor join, and the opening it shares with genesis ([51135e8](https://github.com/ViFiLabs/protocol/commit/51135e85217399fda6506b5f86ee3c785939c938))
* the A_U &lt;-&gt; H_U airlock boundary ([e7cde3a](https://github.com/ViFiLabs/protocol/commit/e7cde3a2c607a081739846623716491e8055d351))
* the core deploys its idle dollars into AYC ([159272e](https://github.com/ViFiLabs/protocol/commit/159272e7580827eb92c6dc68d25621e63b936143))
* the currency registry and the factory binding ([4e9a561](https://github.com/ViFiLabs/protocol/commit/4e9a561a99458f1b904df561c6816d93337d6d93))
* the putFloat and drawFloat pair with a draw ceiling ([b81a868](https://github.com/ViFiLabs/protocol/commit/b81a868195ff93f69132c78321ee4fedef93c0da))
* the router, both directions ([3b7b2eb](https://github.com/ViFiLabs/protocol/commit/3b7b2ebdd9782ab189096b0afd81a8207dffe7c7))
* the router's vpAMM swap executors ([3d5292a](https://github.com/ViFiLabs/protocol/commit/3d5292aa3644b5ecbf88e8dea3aab286ac319619))
* the ssAMM hook prices swaps on the stableswap curve ([a9171e6](https://github.com/ViFiLabs/protocol/commit/a9171e6dde7204e2e746dea7447b2683e9db65ae))
* the ssAMM hook's reserves and share ledger ([0ce8750](https://github.com/ViFiLabs/protocol/commit/0ce8750dbdf056c379549873664bef343c433142))
* the ssAMM stableswap invariant ([6cb9bd2](https://github.com/ViFiLabs/protocol/commit/6cb9bd25243c258c235c2f5d47cf6ab5c0519505))
* the sUSDS yield venue ([c0658ce](https://github.com/ViFiLabs/protocol/commit/c0658cec2ddb48d3a5bb1948ce3278894cf3cc73))
* the vpAMM position is minted through PositionManager ([82a4b61](https://github.com/ViFiLabs/protocol/commit/82a4b61fb5d20d349721e4448dd8bc7d7eda0752))
* **vault:** deploy and bind the float strategy in DeployVifi ([b820da5](https://github.com/ViFiLabs/protocol/commit/b820da54fcb273c3485b63e6e987ad3a45362765))
* **vfe:** exact termination through the collateral-driven door ([81454e6](https://github.com/ViFiLabs/protocol/commit/81454e6530f3d90488ae4f97fc68557e388997cf))
* **vfe:** refuse a terminated VFE, and hold its claims senior ([46ede39](https://github.com/ViFiLabs/protocol/commit/46ede39b3369a80ce3d506f4ab5a97be4a2feda5))
* **vfe:** register one currency in 03_CreateCurrency ([74d3009](https://github.com/ViFiLabs/protocol/commit/74d3009ce6fe075c09a5d063b05be101455ac988))
* **vfe:** terminate exactly, per Theorem 2 ([6d1f549](https://github.com/ViFiLabs/protocol/commit/6d1f5491f448ec99cf3e385e99bf3239fe60a82b))
* **vfe:** terminate on the pro-rata share, not the whole residual ([1d02353](https://github.com/ViFiLabs/protocol/commit/1d023533264d98ecc80174a1a05990128ffaace3))
* **vfe:** terminate on the pro-rata share, not the whole residual ([c6f3505](https://github.com/ViFiLabs/protocol/commit/c6f3505fec4ea6e894532f218021b29425991bbc))
* **vpamm:** contraction, the ledger row and its settlement wrapper ([8015634](https://github.com/ViFiLabs/protocol/commit/801563403b2483bef031074c0306e0940ae8f50e))
* **vpamm:** exit-quadratic root with protocol-favoring down-rounding ([5b48c4c](https://github.com/ViFiLabs/protocol/commit/5b48c4ca3ddfef3c9265c9d5d92486c324518105))
* **vpamm:** expansion primitive ([d07d4fa](https://github.com/ViFiLabs/protocol/commit/d07d4faa466c58c5710aa511fa8f164606bd95a4))
* **vpamm:** expansion primitive ([0584078](https://github.com/ViFiLabs/protocol/commit/05840787facd50d4598d2004ad9a3728a3b6abb5))
* **vpamm:** expansion splits at the equilibrium crossing (Def 6 I3) ([f00a2d8](https://github.com/ViFiLabs/protocol/commit/f00a2d83fe945e6f6eba1131e919f75834d1fd22))
* **vpamm:** the contraction ledger row ([0d46407](https://github.com/ViFiLabs/protocol/commit/0d464070455319c10a43a071c36373c8e96db287))


### Bug Fixes

* assert the vpAMM swap filled, and settle it in one hop ([246fcd6](https://github.com/ViFiLabs/protocol/commit/246fcd6862a1084ea8f01ce3669c80a3e3d49a80))
* assert the zero-navL-drift property and address review findings ([82bf693](https://github.com/ViFiLabs/protocol/commit/82bf69307ea3b43e39bea877e17a3350aba9d049))
* **ayc:** a haircut above 100% is unrepresentable at listing ([c49d723](https://github.com/ViFiLabs/protocol/commit/c49d723e81313cbecc6836ba7ef850f43797baee))
* **ayc:** bound the PSM3 swaps on par instead of on their own quote ([4bd5f26](https://github.com/ViFiLabs/protocol/commit/4bd5f2607b9fecf1ec8f571be654f5f1ddf82dbd))
* **ayc:** let the exposure cap bound principal, and stop clamping value ([3e7f231](https://github.com/ViFiLabs/protocol/commit/3e7f23193d233c75d46d199f46d5cba09afc2b5e))
* **ayc:** move the sUSDS premium bound to config and cite canon on the parameter class ([2a84e2b](https://github.com/ViFiLabs/protocol/commit/2a84e2b84b5314519cb855e2abc0ce02cc93d341))
* **ayc:** refuse uncovered chains by name, and size the testnet currency for a faucet ([671d6e2](https://github.com/ViFiLabs/protocol/commit/671d6e2bd7a30db84d579f222cdd4b67e0cad834))
* **ayc:** resolve the review feedback raised across the [#151](https://github.com/ViFiLabs/protocol/issues/151)-[#163](https://github.com/ViFiLabs/protocol/issues/163) stack ([7a7181d](https://github.com/ViFiLabs/protocol/commit/7a7181d6f30ad8a462edebe53b8c6d942ad98851))
* **ayc:** restore markYield to stage 1 only ([7938adf](https://github.com/ViFiLabs/protocol/commit/7938adf9761b8a32861836f782d386dda6612a1a))
* **ayc:** the allowance clock advances by consumption, not by call ([9e2f23d](https://github.com/ViFiLabs/protocol/commit/9e2f23d1c6d0f4322e47c2a4d4b2fa016ca2e0c0))
* **ayc:** the principal grant belongs to the first mark, not to a zero book ([f04df1e](https://github.com/ViFiLabs/protocol/commit/f04df1e5c5a2b1c79d616afbf52ef1e58ef2c0ad))
* **ayc:** the read boundary contains the value, not only the call ([c27418a](https://github.com/ViFiLabs/protocol/commit/c27418a5ff89fbc53ad1492ebae2dfe355a80c41))
* **ayc:** the stage-3 quote asks the passage its own question ([cefb41d](https://github.com/ViFiLabs/protocol/commit/cefb41df1ad394c77d5b81d8d69decc6b9a4e8f1))
* **ayc:** type the exposure cap in the unit it actually bounds ([3a4eede](https://github.com/ViFiLabs/protocol/commit/3a4eede8ac177509fd2d1a144d6afc1b0ef0abc4))
* bind putFloat/drawFloat to a single deployer-set strategy ([e1a8098](https://github.com/ViFiLabs/protocol/commit/e1a80980b9a854b02730275888dde552bad9c3ed))
* bound the mint at its computed cost, and correct three stale rationales ([70ea3d6](https://github.com/ViFiLabs/protocol/commit/70ea3d6f754cb57124d24751f38eb5480694ab88))
* ci coverage gate failure ([a7f2465](https://github.com/ViFiLabs/protocol/commit/a7f2465e0755ae8aff65ed8bad10aa2cbb4412af))
* ci coverage gate failure ([22ac8be](https://github.com/ViFiLabs/protocol/commit/22ac8bec1dce1138f54c10e18e8643d361e91efe))
* **core:** agree the router's USDC binding with the core's ([d0ccea2](https://github.com/ViFiLabs/protocol/commit/d0ccea2fca5ed1701f1ad7895c15395b273d147b))
* **core:** book expansion holdings at take time ([be34292](https://github.com/ViFiLabs/protocol/commit/be34292a5dea248508da17ac53b55987062c658c))
* **core:** correct the deploy helper's log and revert string ([6d78610](https://github.com/ViFiLabs/protocol/commit/6d78610a5bf9b764996c49b06c7bd6bc35d481f7))
* **core:** name the expansion log's caller ([99db94a](https://github.com/ViFiLabs/protocol/commit/99db94a7a8973d41d9871de8504d3d7268aa96e9))
* **core:** pin the fiat-budget arm where the proof actually holds ([1aec0f5](https://github.com/ViFiLabs/protocol/commit/1aec0f5490e0908ccb2a6329975e2aeec5bae4cb))
* **core:** reattach the differential's run cap, and drop isolate where it buys nothing ([6d9b6c1](https://github.com/ViFiLabs/protocol/commit/6d9b6c1dfd48c8a191302c50d6989fdc8506c802))
* **core:** reattach the differential's run cap, and drop isolate where it buys nothing ([0d664b3](https://github.com/ViFiLabs/protocol/commit/0d664b39e3d2d4f9042dc9b718272ae28ddcb03a))
* **core:** scope the not-implemented errors per library ([b1bb06a](https://github.com/ViFiLabs/protocol/commit/b1bb06a1bc57c62a188cc02436c89afbe8e53587))
* **core:** size the exit's venue draw on the net payment ([2c464bf](https://github.com/ViFiLabs/protocol/commit/2c464bf44ffa2ec031a11f176608bec86d2433f1))
* **core:** split the yield mark by the four-term escrow ([00e1ef7](https://github.com/ViFiLabs/protocol/commit/00e1ef73fc104981f4ae7951c994b3828abf4ed8))
* **core:** tighten I5's band to the drift that does not cancel ([001b2b9](https://github.com/ViFiLabs/protocol/commit/001b2b971d6b229aac0011ae221239f08028caf4))
* correct contract_'s approve bound and FRE-PI order, document dust and test-8 fabrication ([6ff2740](https://github.com/ViFiLabs/protocol/commit/6ff274089f663ced5b91f1eceb0b7002a261bec7))
* correct expand's NatSpec and test-5 claims, collapse a lookup ([a2dea78](https://github.com/ViFiLabs/protocol/commit/a2dea780a16718703a586679c6338eae326c003b))
* default the testnet address knobs to the zero address ([271a31c](https://github.com/ViFiLabs/protocol/commit/271a31c6c700f652383f011ab0ff088fcae5c02d))
* gate openSsammPool to the deployer, once ([a02b82d](https://github.com/ViFiLabs/protocol/commit/a02b82d9161266387e00eecb8885200429a56ce6))
* gate split behind a deployer-set router pointer ([673ea2b](https://github.com/ViFiLabs/protocol/commit/673ea2bf11b33b8840e0226a7f2e4b08fe902701))
* harden clean-room gate with remapping validation and import-only checks ([d9f96d2](https://github.com/ViFiLabs/protocol/commit/d9f96d21608e1b750a1c9520703d28f43a7e23b9))
* harden the seed guards and drop the hardcoded mock-deploy account ([e859c6f](https://github.com/ViFiLabs/protocol/commit/e859c6ffb4e5af4582e5de27251d624e1c82beb0))
* mark NAV_LP with core-maths Definition 4 instead of valuing both legs at par ([aa691f8](https://github.com/ViFiLabs/protocol/commit/aa691f8314692b2d03b27aa821dae090b85fae0b))
* name y()'s out-of-domain overflow instead of a bare panic ([7483769](https://github.com/ViFiLabs/protocol/commit/7483769f6106b70977c37371473611f092c9f943))
* nav sums the registry's positions as well as the singleton's ([e0f72ea](https://github.com/ViFiLabs/protocol/commit/e0f72ea7d94e55b267e535d90fee2b5ea341741a))
* publish the registry entry after the unlock, with its ledgers ([9237726](https://github.com/ViFiLabs/protocol/commit/9237726cc4c96531317b6ab2fd2ab7fab639283f))
* re-record snapshots under the gate profile ([f7556a3](https://github.com/ViFiLabs/protocol/commit/f7556a31acb9dbc70b3807e5682b062c61e9bd11))
* read both wad scales before writing any pool config ([14d6931](https://github.com/ViFiLabs/protocol/commit/14d6931080a225d81b2fdc4bce0f866d779dd0de))
* read the deployed Curve pool's fee() back instead of trusting a non-revert ([422fd49](https://github.com/ViFiLabs/protocol/commit/422fd49142a01d09a02f79a233d609d1806949eb))
* refuse a fiat leg that floors to zero in seedCurrency ([539921f](https://github.com/ViFiLabs/protocol/commit/539921fb8428d6ec6f7340bfd85cda680e9e6457))
* refuse a genesis whose pool leg floors to zero ([7d3910c](https://github.com/ViFiLabs/protocol/commit/7d3910c0ed3348049bbea6eb6f94ad86732bc76c))
* rename pR to rho and earn back the D and inversion test credits ([7ce9938](https://github.com/ViFiLabs/protocol/commit/7ce9938f9239a28fb842bc8042299c8310af3cde))
* resolve clean-room imports and remappings to real paths, not text patterns ([6eb13d2](https://github.com/ViFiLabs/protocol/commit/6eb13d28468742e9e0a50dc1a6f71f9c6a2efce2))
* seedCurrency reconstructs genesis from the rate it was built at ([ebb3339](https://github.com/ViFiLabs/protocol/commit/ebb3339017741340ff022f38d62299d28cc6b3d8))
* split mints into the parked books, not to a user ([6922e02](https://github.com/ViFiLabs/protocol/commit/6922e02b27c712fcc5803ad4748d4aa7fc9bad2a))
* **ssamm:** bind Ann to A_ss * n^n, as the reference model does ([3ece5ed](https://github.com/ViFiLabs/protocol/commit/3ece5ed5823bb432078c7994528ab0cc9c27e956))
* **ssamm:** bound the counter-leg iterate and name what it refuses ([fdfa92b](https://github.com/ViFiLabs/protocol/commit/fdfa92bdf9475ebafdc5be0ff4d6873dab891aec))
* **ssamm:** refuse a trade that prices to nothing, annotate the book fee ([717fb12](https://github.com/ViFiLabs/protocol/commit/717fb12f44f0c0dcbafa051aae74d0526333a31b))
* **ssamm:** state the book's two-leg precondition where it is read ([9642789](https://github.com/ViFiLabs/protocol/commit/964278996dfeb3e7cfdbdaba43e2df89bd3affb1))
* **ssamm:** take the fee for the book, and say where each residue goes ([ad4707c](https://github.com/ViFiLabs/protocol/commit/ad4707c2b94299ed45350a04963250b3c35e86e0))
* take the hook's deployer as a constructor argument ([8d25aa6](https://github.com/ViFiLabs/protocol/commit/8d25aa693a17584cf4d1fb57413feeaf130fe4a4))
* the factory prices and seeds on the scale the hook froze ([d0f2b56](https://github.com/ViFiLabs/protocol/commit/d0f2b563313754c79e71fd08672a2ed9fb2be999))
* the reserve correction cannot panic or under-correct ([ad90a60](https://github.com/ViFiLabs/protocol/commit/ad90a60792d9f5a2fa779d9fbb6d22e5552ed9ee))
* the ssAMM seed scales its fiat leg to that leg's own decimals ([732daad](https://github.com/ViFiLabs/protocol/commit/732daad9441e646c0f67f901b5fe97936c77d5fb))
* the ssAMM's rounding residue stays with the pool ([9ab1cf2](https://github.com/ViFiLabs/protocol/commit/9ab1cf2439197e81767c0b637449b3800ca2df47))
* use forward-slash submodule keys in foundry.lock ([1eda00e](https://github.com/ViFiLabs/protocol/commit/1eda00e94a9575b98ac4d1c6105c21378674a312))
* validate the registry key and the minted liquidity at the custody boundary ([cfe8423](https://github.com/ViFiLabs/protocol/commit/cfe8423e3cda52355be2b86096f094e58aaf3cbb))
* **vfe:** size the testnet currency to one faucet claim ([7a9ce94](https://github.com/ViFiLabs/protocol/commit/7a9ce9408394b52e28370a907a1c12f0f45e0204))
* **vificore,docs:** :added suggestion 3 from codex's review - Move poke before the getter section ([388cc9a](https://github.com/ViFiLabs/protocol/commit/388cc9af37519e267cca9a58994924b0efcc7335))
* **vifiRouter,test:** restore router and valuation coverage ([85ed669](https://github.com/ViFiLabs/protocol/commit/85ed6695deec97de2c27618bfec3c4f32c7ebe6e))
* **vpamm:** apply the session-caller ruling and give the dust fuzz a bound ([aecafce](https://github.com/ViFiLabs/protocol/commit/aecafce48ea968431c1ef51770be450973feffe9))
* **vpamm:** guard the exit on what it consumed, not on its root ([0d42399](https://github.com/ViFiLabs/protocol/commit/0d4239977fc769d08ed3a55c8dada125295cf635))
* **vpamm:** refuse a row that takes a commitment and returns nothing ([8210591](https://github.com/ViFiLabs/protocol/commit/8210591fbb2490ccf8153622bf8194c7fc71ffd3))

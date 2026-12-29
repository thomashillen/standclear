"""Pure accounting tests. These never build, launch, or invoke Xcode tools."""

import argparse
import copy
import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

import native_gate as gate


INVENTORY = ["StandClearTests/LogicTests/testFirst", "StandClearTests/LogicTests/testSecond",
             "StandClearUITests/StandClearUITests/testFirst", "StandClearUITests/StandClearUITests/testSecond"]
IDENTITY = {"source": "a" * 40, "head": "b" * 40, "run": "1", "attempt": "1", "xcode": "Xcode example", "sdk": "26", "sdk_build": "example", "source_files": {"source.swift": "sha256:example"}}
SIMULATOR = {"model": "example-model", "model_name": "iPhone Example", "runtime": "example-runtime", "version": "26", "build": "example"}


def enumeration(inventory=INVENTORY):
    return {"errors": [], "values": [{"testPlan": "StandClear", "disabledTests": [],
                                       "enabledTests": [{"identifier": t + "()"} for t in inventory]}]}


def results(cases):
    device = {"platform": "iOS Simulator", "modelName": "iPhone Example", "osVersion": "26", "osBuildNumber": "example", "architecture": "arm64", "deviceId": "local-device"}
    nodes = []
    for case in cases:
        _, name, method = case.split("/")
        nodes.append({"nodeType": "Test Case", "name": method + "()", "nodeIdentifier": name + "/" + method + "()",
                      "nodeIdentifierURL": "test://com.apple.xcode/StandClear/" + case, "result": "Passed"})
    tree = {"devices": [device], "testNodes": [{"nodeType": "Test Plan", "name": "StandClear", "result": "Passed", "children": nodes}]}
    summary = {"result": "Passed", "passedTests": len(cases), "totalTestCount": len(cases), "failedTests": 0, "skippedTests": 0,
               "expectedFailures": 0, "testFailures": [], "startTime": 1.0, "finishTime": 2.0,
               "devicesAndConfigurations": [{"device": device, "passedTests": len(cases), "failedTests": 0, "skippedTests": 0, "expectedFailures": 0}]}
    return tree, summary


class FocusedTests(unittest.TestCase):
    prefix = "StandClearUITests/StandClearUITests/"
    inventory = INVENTORY + ["StandClearUITests/StandClearUITests/" + name for name in sorted(
        {gate.LAUNCH} | gate.ALERTS | gate.DIRECTIONS | gate.ARRIVALS | gate.RECOVERY)]

    def test_focused_runner_matches_result_and_full_requires_arm(self):
        _, summary = results(INVENTORY)
        device = summary["devicesAndConfigurations"][0]["device"]
        for label, arch, cpu in (("macos-26-intel", "X64", "x86_64"), ("macos-26", "ARM64", "arm64")):
            with patch.dict(gate.os.environ, NATIVE_RUNNER=label, RUNNER_ARCH=arch), patch.object(
                    gate, "command", return_value=cpu) as command:
                runner = gate.focused_runner()
                command.assert_called_once_with(["uname", "-m"])
            self.assertEqual(runner, {"label": label, "runner_arch": arch, "host_cpu": cpu})
            device["architecture"] = cpu
            gate.validate_device(summary, SIMULATOR, runner["host_cpu"])
            if cpu == "x86_64":
                with self.assertRaises(ValueError):
                    gate.validate_device(summary, SIMULATOR)
            device["architecture"] = "arm64" if cpu == "x86_64" else "x86_64"
            with self.assertRaises(ValueError):
                gate.validate_device(summary, SIMULATOR, runner["host_cpu"])

    def test_runner_label_advertisement_and_host_must_agree(self):
        for label, arch, cpu in (("macos-26-intel", "ARM64", "arm64"),
                                 ("macos-26", "X64", "arm64"),
                                 ("macos-26-intel", "ARM64", "x86_64"),
                                 ("macos-26-intel", "X64", "arm64"),
                                 ("macos-26", "X64", "x86_64"),
                                 ("macos-26", "ARM64", "x86_64"),
                                 ("unknown", "X64", "x86_64"),
                                 ("macos-26-intel", "", "x86_64")):
            with patch.dict(gate.os.environ, NATIVE_RUNNER=label, RUNNER_ARCH=arch), patch.object(
                    gate, "command", return_value=cpu), self.assertRaises(ValueError):
                gate.focused_runner()

    def test_policy_and_alert_selections(self):
        policy = gate.focused_plan(self.inventory, [".github/workflows/ios.yml"])
        self.assertEqual(policy["selected"], INVENTORY[:2] + [self.prefix + gate.LAUNCH])
        alerts = gate.focused_plan(self.inventory, ["ios/StandClear/TransitArtwork.swift"])
        self.assertEqual(set(alerts["selected"]), set(policy["selected"]) |
                         {self.prefix + name for name in gate.ALERTS})
        self.assertEqual(alerts["unselected_ui"], sorted(set(self.inventory) - set(alerts["selected"])))
        with self.assertRaises(ValueError):
            gate.validate_receipt(dict(alerts, schema=1, complete=True, stage="focused",
                                       inventory=sorted(self.inventory), identity=IDENTITY, xcodebuild_exit=0), IDENTITY)

    def test_route_panel_requires_done_and_collapse_cases(self):
        paths = ["ios/StandClear/MapShell.swift", "ios/StandClear/PlacePreview.swift"]
        cases = [self.prefix + name for name in (
            "testDoneClearsActivePlaceRouteInOneTap", "testPlaceRouteCanCollapseRestoreAndClear",
            "testPlaceRouteCollapseAtLargestText", "testStationRouteCanRestoreStepsAfterShowingMap")]
        inventory = self.inventory + cases + [self.prefix + name for name in (
            "testLineBrowserRowsRemainReadableAtLargestTextAcrossLayouts",
            "testSettingsFromMoreStaysVisibleAcrossLayouts",
            "testTemporalTrainMovesRelativeToReferenceAndResumesAfterBackground")]
        baseline = gate.focused_plan(inventory, paths[:1])["selected"]
        self.assertCountEqual(gate.focused_plan(inventory, paths)["selected"], baseline + cases)
        with self.assertRaisesRegex(ValueError, "Missing focused UI"):
            gate.focused_plan([t for t in inventory if t != cases[0]], paths)

    def test_ride_instructions_keep_route_and_prediction_coverage(self):
        paths = ["ios/StandClear/DirectionsView.swift", "ios/StandClear/PlacePreview.swift"]
        required = [self.prefix + name for name in (
            "testLTripShowsRideToEighthAvenueWithoutCompassLabel", "testJamaicaBoundEUsesNorthboundPlatformPrediction",
            "testMuseumTransferShowsBothServicesAndInterchangeOnMainMap",
            "testMuseumTransferRetainsBoardingChoiceAtLargestText", "testSavedHomeAndWorkUseSeparateSearchRows",
            "testExpandedPlaceSearchPreview",
            "testScheduledLeffertsSearchOpensWithoutInventingPredictions", "testDoneClearsActivePlaceRouteInOneTap",
            "testPlaceRouteCanCollapseRestoreAndClear", "testPlaceRouteCollapseAtLargestText",
            "testStationRouteCanRestoreStepsAfterShowingMap")]
        inventory = self.inventory + [self.prefix + name for name in (
            "testLineBrowserRowsRemainReadableAtLargestTextAcrossLayouts",
            "testSettingsFromMoreStaysVisibleAcrossLayouts",
            "testTemporalTrainMovesRelativeToReferenceAndResumesAfterBackground")]
        baseline = gate.focused_plan(inventory, paths[1:])["selected"]
        self.assertCountEqual(gate.focused_plan(inventory + required, paths)["selected"], baseline + required)
        for case in required:
            with self.assertRaisesRegex(ValueError, "Missing focused UI"):
                gate.focused_plan(inventory + [t for t in required if t != case], paths)

    def test_search_adds_favorite_without_replacing_broad_coverage(self):
        extra = ["testLineBrowserRowsRemainReadableAtLargestTextAcrossLayouts",
                 "testSettingsFromMoreStaysVisibleAcrossLayouts",
                 "testTemporalTrainMovesRelativeToReferenceAndResumesAfterBackground"]
        inventory = self.inventory + [self.prefix + name for name in extra]
        required = [self.prefix + name for name in (
            "testFavoriteStationPersistsAndOpensFromNearbyWithoutLocation",
            "testSavedHomeAndWorkUseSeparateSearchRows", "testExpandedPlaceSearchPreview")]
        paths = ["ios/StandClear/StationBrowser.swift", "ios/StandClearUITests/StandClearUITests.swift"]
        baseline = gate.focused_plan(inventory + required, paths)
        for case in required:
            with self.assertRaisesRegex(ValueError, "Missing focused UI cases"):
                gate.focused_plan(inventory + [item for item in required if item != case],
                                  paths + ["ios/StandClear/PlaceSearchView.swift"])
        paths.append("ios/StandClear/PlaceSearchView.swift")
        plan = gate.focused_plan(inventory + required, paths)
        self.assertTrue(set(required).isdisjoint(baseline["selected"]))
        self.assertEqual(plan["selected"], sorted(baseline["selected"] + required))
        with self.assertRaisesRegex(ValueError, "Missing focused UI cases"):
            gate.focused_plan(inventory, paths)

    def test_station_cards_add_required_cases_to_broad_coverage(self):
        extra = ["testLineBrowserRowsRemainReadableAtLargestTextAcrossLayouts",
                 "testSettingsFromMoreStaysVisibleAcrossLayouts",
                 "testTemporalTrainMovesRelativeToReferenceAndResumesAfterBackground"]
        cases = [self.prefix + name for name in (
            "testStationArrivalCoverPreservesDuplicateNameIdentityAcrossLayouts",
            "testBusyStationArrivalGroupsExpandIndependently",
            "testStationDensityAtLargestAccessibilityText",
            "testStationDensityInExpandedControlRegion",
            "testStationAdvisoryStaysOpenWhenArrivalsRecoverToOverflow",
            "testStationAdvisorySurvivesFailedRetryAndRecovers")]
        inventory = self.inventory + [self.prefix + name for name in extra] + cases
        paths = ["ios/StandClear/StationBrowser.swift"]
        baseline = gate.focused_plan(inventory, paths)
        paths.append("ios/StandClear/StationAlerts.swift")
        self.assertEqual(gate.focused_plan(inventory, paths)["selected"], sorted(baseline["selected"] + cases))
        with self.assertRaisesRegex(ValueError, "Missing focused UI cases"):
            gate.focused_plan(inventory[:-1], paths)

        catalog = self.prefix + "testScheduledLeffertsSearchOpensWithoutInventingPredictions"
        paths = [paths[0], "ios/StandClear/TransitModels.swift", "ios/StandClear/TransitStore.swift"]
        with self.assertRaisesRegex(ValueError, "Missing focused UI cases"):
            gate.focused_plan(inventory, paths)
        self.assertEqual(gate.focused_plan(inventory + [catalog], paths)["selected"],
                         sorted(baseline["selected"] + cases + [catalog]))

    def test_marker_unit_is_required_on_its_branch(self):
        branch = "fix/native-alert-accessibility-marker"
        paths = ["ios/StandClear/TransitArtwork.swift"]
        with self.assertRaisesRegex(ValueError, "marker unit"):
            gate.focused_plan(self.inventory, paths, branch)
        case = "StandClearTests/StationAlertsTests/testAdvisoryAccessibilityMarkersPreserveRouteSpeechAndOutageWording"
        self.assertIn(case, gate.focused_plan(self.inventory + [case], paths, branch)["selected"])

    def test_transfer_regressions_are_mandatory(self):
        paths = ["ios/StandClear/DirectionsView.swift", "ios/StandClear/NearbyGlanceProjection.swift"]
        for method in ("testRetryArrivalsRestoresSelectedBroadwayTransfer",
                       "testStationObservationReconciliationExpanded",
                       "testPlaceDestinationEditingPreservesManualOrigin",
                       "testAdvisoryRouteBulletsAtLargestText"):
            case = self.prefix + method
            self.assertIn(case, gate.focused_plan(self.inventory, paths)["selected"])
            with self.assertRaises(ValueError):
                gate.focused_plan([t for t in self.inventory if t != case], paths[:1],
                                  "feat/native-glance-following-train")

    def test_a_schedule_asset_requires_branch_navigation_in_addition_to_fallback(self):
        case = self.prefix + "testScheduledABranchesDistinguishStopsAndOpenFarRockaway"
        inventory = self.inventory + [self.prefix + name for name in (
            "testLineBrowserRowsRemainReadableAtLargestTextAcrossLayouts",
            "testSettingsFromMoreStaysVisibleAcrossLayouts",
            "testTemporalTrainMovesRelativeToReferenceAndResumesAfterBackground",
        )]
        paths = ["ios/StandClear/Assets.xcassets/AScheduledStops.dataset/examples.json"]
        baseline = gate.focused_plan(inventory, ["ios/new-file"])["selected"]
        with self.assertRaisesRegex(ValueError, "Missing focused UI"):
            gate.focused_plan(inventory, paths)
        self.assertCountEqual(gate.focused_plan(inventory + [case], paths)["selected"], baseline + [case])

    def test_unknown_scope_falls_back_and_missing_cases_fail(self):
        extra = ["testLineBrowserRowsRemainReadableAtLargestTextAcrossLayouts",
                 "testSettingsFromMoreStaysVisibleAcrossLayouts",
                 "testTemporalTrainMovesRelativeToReferenceAndResumesAfterBackground"]
        paths = ["ios/new-file"]
        plan = gate.focused_plan(self.inventory + [self.prefix + t for t in extra], paths)
        self.assertTrue(plan["broad_fallback"])
        self.assertEqual(plan["unselected_ui"], INVENTORY[2:])
        for inventory in ([], INVENTORY, self.inventory, self.inventory * 2):
            with self.assertRaises(ValueError):
                gate.focused_plan(inventory, paths)
        with self.assertRaises(ValueError):
            gate.focused_plan(self.inventory, [])

    def test_exact_mixed_results(self):
        cases = gate.focused_plan(self.inventory, ["ios/ci/native_gate.py"])["selected"]
        tree, summary = results(cases)
        self.assertEqual(gate.validate_results(tree, summary, cases), cases)
        for actual in ([], cases[:-1], cases[1:], cases + cases[:1], cases + INVENTORY[2:]):
            with self.assertRaises(ValueError):
                gate.validate_results(*results(actual), cases)
        for key in ("failedTests", "skippedTests"):
            with self.assertRaises(ValueError):
                gate.validate_results(tree, dict(summary, **{key: 1}), cases)
        with self.assertRaises(ValueError):
            gate.validate_device(summary, dict(SIMULATOR, version="other"))

    def test_parent_order_is_binding(self):
        base, head = "a" * 40, "b" * 40
        with patch.dict(gate.os.environ, {"PR_BASE_SHA": base}), patch.object(gate, "command") as cmd:
            cmd.side_effect = [base + " " + head, "ios/a\0ios/b\0", head + " " + base]
            self.assertEqual(gate.focused_changes(head)[0], base)
            with self.assertRaises(ValueError):
                gate.focused_changes(head)


class AccountingTests(unittest.TestCase):
    def test_wrong_pr_head_metadata_rejected_before_reading_checkout(self):
        with patch.dict(gate.os.environ, {"PR_HEAD_SHA": "b" * 40}), patch.object(gate, "command") as command:
            with self.assertRaisesRegex(ValueError, "PR head metadata"):
                gate.identity("c" * 40)
            command.assert_not_called()

    def test_compiled_enumeration_partitions_cover_new_cases_once(self):
        document = enumeration(INVENTORY + ["StandClearUITests/StandClearUITests/testNew"])
        inventory = gate.enumeration_cases(document)
        selected = [case for stage in gate.STAGES for case in gate.partition(inventory, stage)]
        self.assertEqual(sorted(selected), inventory)
        self.assertEqual(len(selected), len(set(selected)))

    def test_disabled_duplicate_unknown_target_and_schema_fail_closed(self):
        bad = []
        document = enumeration()
        document["values"][0]["disabledTests"] = [{"identifier": INVENTORY[0]}]
        bad.append(document)
        bad.append(enumeration(INVENTORY + [INVENTORY[0]]))
        bad.append(enumeration(INVENTORY + ["OtherTests/Tests/testExtra"]))
        document = enumeration()
        document["unexpected"] = []
        bad.append(document)
        document = enumeration()
        document["errors"] = ["partial discovery"]
        bad.append(document)
        for document in bad:
            with self.subTest(document=document), self.assertRaises(ValueError):
                gate.enumeration_cases(document)

    def test_valid_results_and_runtime_warnings(self):
        tree, summary = results(INVENTORY)
        tree["testNodes"][0]["children"][0]["children"] = [{"nodeType": "Runtime Warning", "name": "Native framework warning"}]
        self.assertEqual(gate.validate_results(tree, summary, INVENTORY), INVENTORY)
        gate.validate_device(summary, SIMULATOR)

    def test_missing_duplicate_extra_and_skipped_case_rejected(self):
        for cases in (INVENTORY[:-1], INVENTORY + [INVENTORY[0]], INVENTORY + ["StandClearUITests/StandClearUITests/testUnexpected"]):
            with self.subTest(cases=cases), self.assertRaises(ValueError):
                gate.validate_results(*results(cases), INVENTORY)
        tree, summary = results(INVENTORY)
        tree["testNodes"][0]["children"][0]["result"] = "Skipped"
        with self.assertRaises(ValueError):
            gate.validate_results(tree, summary, INVENTORY)

    def test_repeated_execution_children_and_unknown_nodes_rejected(self):
        for kind in ("Test Case Run", "Unknown New Schema"):
            tree, summary = results(INVENTORY)
            tree["testNodes"][0]["children"][0]["children"] = [{"nodeType": kind, "result": "Passed"}]
            with self.subTest(kind=kind), self.assertRaises(ValueError):
                gate.validate_results(tree, summary, INVENTORY)

    def test_summary_counts_status_configuration_and_time_must_agree(self):
        mutations = [{"passedTests": 99}, {"totalTestCount": 99}, {"skippedTests": 1}, {"failedTests": 1},
                     {"expectedFailures": 1}, {"result": "Failed"}, {"testFailures": [{}]}, {"finishTime": 0},
                     {"finishTime": float("nan")}, {"devicesAndConfigurations": []}]
        for mutation in mutations:
            tree, summary = results(INVENTORY)
            summary.update(mutation)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                gate.validate_results(tree, summary, INVENTORY)

    def test_conflicting_identity_and_result_device_rejected(self):
        tree, summary = results(INVENTORY)
        tree["testNodes"][0]["children"][0]["nodeIdentifier"] = "Other/testWrong()"
        with self.assertRaises(ValueError):
            gate.validate_results(tree, summary, INVENTORY)
        _, summary = results(INVENTORY)
        summary["devicesAndConfigurations"][0]["device"]["modelName"] = "Different iPhone"
        with self.assertRaises(ValueError):
            gate.validate_device(summary, SIMULATOR)

    def test_missing_xcresult_info_is_not_reconstructed(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(gate, "command") as command:
            with self.assertRaisesRegex(ValueError, "Info.plist"):
                gate.result_exports(Path(directory))
            command.assert_not_called()

    def test_symbolic_result_bundle_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(gate, "command") as command:
            root = Path(directory)
            (root / "original").mkdir()
            (root / "link").symlink_to(root / "original", target_is_directory=True)
            with self.assertRaisesRegex(ValueError, "symbolic xcresult"):
                gate.result_exports(root / "link")
            command.assert_not_called()


class AggregateTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.artifacts = self.root / "artifacts"
        for stage in gate.STAGES:
            directory = self.artifacts / stage
            directory.mkdir(parents=True)
            receipt = {"schema": 1, "complete": True, "stage": stage, "identity": copy.deepcopy(IDENTITY),
                       "simulator": SIMULATOR, "inventory": INVENTORY, "selected": gate.partition(INVENTORY, stage), "xcodebuild_exit": 0}
            gate.write_json(directory / "receipt.json", receipt)
            gate.write_json(directory / "enumeration.json", enumeration())
            tree, summary = results(receipt["selected"])
            gate.write_json(directory / "tests.json", tree)
            gate.write_json(directory / "summary.json", summary)
            (directory / "Tests.xcresult").mkdir()
            (directory / "Tests.xcresult/Info.plist").write_bytes(b"retained result fixture")
            data = b"retained own binary"
            with tarfile.open(directory / "products.tar.gz", "w:gz") as archive:
                entry = tarfile.TarInfo("App.app/App")
                entry.size = len(data)
                archive.addfile(entry, io.BytesIO(data))
            manifest = {"App.app/App": "sha256:" + gate.digest(data)}
            gate.write_json(directory / "products-before.json", manifest)
            gate.write_json(directory / "products-after.json", manifest)
            self.rehash(stage)

    def rehash(self, stage):
        directory = self.artifacts / stage
        gate.write_json(directory / "files.json", gate.files_manifest(directory, exclude=("files.json",)))

    def execute(self, upstream=None, focused=False, output="aggregate"):
        args = argparse.Namespace(focused=focused, artifacts=str(self.artifacts), output=str(self.root / output), head_sha="b" * 40,
                                  upstream_results=json.dumps(upstream or {"unit": {"result": "success", "outputs": {}}, "ui": {"result": "success", "outputs": {}}}))
        def exports(bundle):
            return gate.read_json(bundle.parent / "tests.json"), gate.read_json(bundle.parent / "summary.json")
        with patch.object(gate, "identity", return_value=IDENTITY), patch.object(gate, "result_exports", side_effect=exports):
            gate.aggregate(args)

    def focused_artifacts(self, launch_only=False):
        context = {"base": "c" * 40, "tree": "d" * 40, "branch": "feature",
                   "runner": {"label": "macos-26", "runner_arch": "ARM64", "host_cpu": "arm64"},
                   "paths": [".github/workflows/ios.yml" if launch_only else "ios/StandClear/StationAlerts.swift"]}
        mock = patch.object(gate, "focused_context", return_value=context)
        mock.start()
        self.addCleanup(mock.stop)
        inventory = sorted(FocusedTests.inventory)
        plan = gate.stage_plan(inventory, context)
        for stage in gate.STAGES:
            directory = self.artifacts / stage
            if launch_only and stage == "ui-1":
                directory.rename(self.root / "unused")
                continue
            receipt = gate.read_json(directory / "receipt.json")
            receipt.update(inventory=inventory, focus=plan, selected=gate.partition(plan["selected"], stage))
            receipt["passed_ids"] = receipt["selected"]
            gate.write_json(directory / "receipt.json", receipt)
            gate.write_json(directory / "enumeration.json", enumeration(inventory))
            tree, summary = results(receipt["selected"])
            gate.write_json(directory / "tests.json", tree)
            gate.write_json(directory / "summary.json", summary)
            self.rehash(stage)
            directory.rename(self.artifacts / ("native-ios-1-1-" + stage))
        return plan

    def test_focused_exact_union_excludes_unselected_ui(self):
        plan = self.focused_artifacts()
        self.execute(focused=True)
        report = gate.read_json(self.root / "aggregate/aggregate.json")
        self.assertEqual(report["passed_ids"], plan["selected"])
        self.assertEqual(report["focus"], plan)
        self.assertTrue(plan["unselected_ui"])

    def test_launch_only_has_one_nonempty_ui_shard(self):
        self.assertEqual(self.focused_artifacts(True)["shards"], [0])
        self.execute(focused=True)

    def test_focused_missing_shard_cannot_pass(self):
        self.focused_artifacts()
        (self.artifacts / "native-ios-1-1-ui-1").rename(self.root / "missing")
        with self.assertRaisesRegex(ValueError, "aggregate coverage"):
            self.execute(focused=True)

    def test_focused_wrong_artifact_attempt_name(self):
        self.focused_artifacts()
        (self.artifacts / "native-ios-1-1-unit").rename(self.artifacts / "native-ios-1-2-unit")
        with self.assertRaisesRegex(ValueError, "artifact name"):
            self.execute(focused=True)

    def test_focused_rehashed_invalid_receipts(self):
        plan = self.focused_artifacts()
        name = "native-ios-1-1-ui-0"
        path = self.artifacts / name / "receipt.json"
        original = gate.read_json(path)
        invalid = [
            dict(identity=dict(IDENTITY, attempt="2")),
            dict(selected=plan["selected"]),
            dict(passed_ids=[]),
            dict(focus=dict(plan, selected=[])),
            dict(focus=dict(plan, tree="e" * 40)),
            dict(focus=dict(plan, runner=dict(plan["runner"], host_cpu="x86_64"))),
        ]
        for index, changes in enumerate(invalid):
            with self.subTest(changes=changes):
                gate.write_json(path, dict(original, **changes))
                self.rehash(name)
                with self.assertRaisesRegex(ValueError, "mismatch|Partition differs|Pass manifest differs"):
                    self.execute(focused=True, output=f"invalid-{index}")

    def test_focused_intel_host_rejected_even_if_label_matches_cpu(self):
        with patch.object(gate, "focused_changes", return_value=("c" * 40, [])), patch.dict(
                gate.os.environ, NATIVE_RUNNER="macos-26-intel", RUNNER_ARCH="X64"), patch.object(
                gate, "command", return_value="x86_64"), self.assertRaisesRegex(ValueError, "Apple Silicon"):
            gate.focused_context(IDENTITY["head"])

    def test_focused_skipped_ui_fails(self):
        self.focused_artifacts()
        with self.assertRaisesRegex(ValueError, "Upstream"):
            self.execute({"unit": {"result": "success"}, "ui": {"result": "skipped"}}, focused=True)

    def test_complete_three_stage_aggregate_passes(self):
        self.execute()
        self.assertEqual(gate.read_json(self.root / "aggregate/aggregate.json")["passed"], len(INVENTORY))

    def test_missing_stage_rejected(self):
        (self.artifacts / "ui-1/receipt.json").unlink()
        with self.assertRaisesRegex(ValueError, "stage artifact receipt"):
            self.execute()

    def test_extra_artifact_without_receipt_rejected(self):
        (self.artifacts / "unaccounted-artifact").mkdir()
        with self.assertRaisesRegex(ValueError, "stage artifacts"):
            self.execute()

    def test_symbolic_stage_directory_rejected(self):
        original = self.artifacts / "ui-1"
        target = self.root / "other"
        original.rename(target)
        original.symlink_to(target, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "stage artifacts"):
            self.execute()

    def test_duplicate_stage_rejected(self):
        path = self.artifacts / "ui-1/receipt.json"
        receipt = gate.read_json(path)
        receipt["stage"] = "ui-0"
        receipt["selected"] = gate.partition(INVENTORY, "ui-0")
        gate.write_json(path, receipt)
        self.rehash("ui-1")
        with self.assertRaisesRegex(ValueError, "Duplicate stage"):
            self.execute()

    def test_cross_source_or_attempt_receipt_rejected(self):
        for key, value in (("source", "c" * 40), ("attempt", "2")):
            receipt = gate.read_json(self.artifacts / "ui-1/receipt.json")
            receipt["identity"] = dict(IDENTITY, **{key: value})
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "Source/run/attempt/toolchain"):
                gate.validate_receipt(receipt, IDENTITY)

    def test_artifact_tamper_rejected(self):
        (self.artifacts / "ui-1/Tests.xcresult/Info.plist").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "file/hash mismatch"):
            self.execute()

    def test_product_mutation_rejected_even_with_fresh_outer_hashes(self):
        gate.write_json(self.artifacts / "ui-1/products-after.json", {"App.app/App": "sha256:changed"})
        self.rehash("ui-1")
        with self.assertRaisesRegex(ValueError, "Binary archive/manifest"):
            self.execute()

    def test_cancelled_dependency_cannot_pass_aggregate(self):
        with self.assertRaisesRegex(ValueError, "Upstream"):
            self.execute({"unit": {"result": "success"}, "ui": {"result": "cancelled"}})
        self.assertEqual(gate.read_json(self.root / "aggregate/aggregate.json")["result"], "Failed")


class FailedRunEvidenceTests(unittest.TestCase):
    def test_failed_log_diagnostics_are_bounded_sanitized_and_xctest_only(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "test.log"
            lines = [
                "unrelated TOKEN=do-not-print",
                "Test Case '-[StandClearUITests.StandClearUITests testStationCover]' failed (1.23 seconds).",
                "/Users/runner/work/standclear/ios/StandClearUITests/StandClearUITests.swift:123: error: -[StandClearUITests.StandClearUITests testStationCover] : XCTAssertTrue failed - https://example.invalid/private token=abc123",
                "Test Case '-[StandClearUITests.StandClearUITests testStationCover]' failed (1.23 seconds).",
            ]
            for index in range(gate.FAILURE_DIAGNOSTIC_LIMIT + 3):
                lines.append(f"Test Case '-[StandClearUITests.StandClearUITests testExtra{index}]' failed (1 second).")
            log.write_text("\n".join(lines))

            diagnostics = gate.failure_diagnostics(log)

            self.assertEqual(len(diagnostics), gate.FAILURE_DIAGNOSTIC_LIMIT)
            self.assertEqual(diagnostics[0], "failed test: -[StandClearUITests.StandClearUITests testStationCover]")
            self.assertIn("StandClearUITests.swift:123: error:", diagnostics[1])
            self.assertIn("[redacted-url]", diagnostics[1])
            self.assertIn("[redacted-credential]", diagnostics[1])
            self.assertNotIn("/Users/runner", "\n".join(diagnostics))
            self.assertNotIn("do-not-print", "\n".join(diagnostics))

    def test_missing_or_symbolic_failed_log_has_no_diagnostics(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.assertEqual(gate.failure_diagnostics(root / "missing.log"), [])
            target = root / "target.log"
            target.write_text("Test Case '-[StandClearUITests.StandClearUITests testExample]' failed")
            link = root / "link.log"
            link.symlink_to(target)
            self.assertEqual(gate.failure_diagnostics(link), [])

    def exercise_failed_test(self, capture_fails=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output, derived = root / "output", root / "derived"
            products = derived / "Build/Products"
            products.mkdir(parents=True)
            (products / "App").write_bytes(b"compiled fixture binary")
            (products / "StandClear.xctestrun").write_bytes(b"compiled fixture test configuration")

            def command(args, log=None):
                Path(log).write_text("retained command log")
                if Path(log).name == "enumeration.log":
                    gate.write_json(output / "enumeration.json", enumeration())
                elif Path(log).name == "test.log":
                    (output / "Tests.xcresult").mkdir()
                    (output / "Tests.xcresult/original-data").write_bytes(b"original interrupted result")
                    raise ValueError("Original xcodebuild test failure: exit65")

            args = argparse.Namespace(focused=False, stage="unit", simulator="fixture", output=str(output), head_sha="b" * 40)
            original_capture = gate.retain_products
            with patch.object(gate, "identity", return_value=IDENTITY), patch.object(gate, "simulator_identity", return_value=SIMULATOR), \
                    patch.object(gate.tempfile, "mkdtemp", return_value=str(derived)), patch.object(gate, "command", side_effect=command), \
                    patch.object(gate, "retain_products", side_effect=OSError("secondary capture failure") if capture_fails else original_capture) as capture, \
                    patch("sys.stderr", new_callable=io.StringIO):
                with self.assertRaisesRegex(ValueError, "Original xcodebuild test failure: exit65"):
                    gate.run_stage(args)
                capture.assert_called_once()
            receipt = gate.read_json(output / "receipt.json")
            self.assertFalse(receipt["complete"])
            self.assertNotEqual(receipt.get("xcodebuild_exit"), 0)
            self.assertEqual(receipt["error"], "Original xcodebuild test failure: exit65")
            self.assertEqual((output / "Tests.xcresult/original-data").read_bytes(), b"original interrupted result")
            self.assertEqual(gate.read_json(output / "files.json"), gate.files_manifest(output, exclude=("files.json",)))
            if capture_fails:
                self.assertEqual(receipt["capture_error"], "secondary capture failure")
            else:
                self.assertEqual(gate.archive_manifest(output / "products.tar.gz"), gate.read_json(output / "products-before.json"))
                self.assertEqual(gate.read_json(output / "products-before.json"), gate.read_json(output / "products-after.json"))

    def test_failed_test_retains_own_products_and_original_failure(self):
        self.exercise_failed_test()

    def test_secondary_capture_failure_cannot_replace_original_verdict(self):
        self.exercise_failed_test(capture_fails=True)


if __name__ == "__main__":
    unittest.main()

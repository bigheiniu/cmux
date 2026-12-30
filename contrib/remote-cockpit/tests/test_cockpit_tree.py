"""Free-layout model tests: python3 -m unittest discover -s contrib/remote-cockpit/tests"""
import os
import shlex
import time
import importlib.machinery
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent


def load():
    loader = importlib.machinery.SourceFileLoader("cockpit", str(HERE / "cmux-cockpit"))
    spec = importlib.util.spec_from_loader("cockpit", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class Base(unittest.TestCase):
    def setUp(self):
        self.ck = load()
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.ck.CONFIG_ROOT = root / "config"
        self.ck.CACHE_ROOT = root / "cache"
        self.rpc = []
        self.kicked = []
        self.ck.cmux_bg = lambda *a: None
        self.ck.spawn_rebuild = lambda h, t: self.rpc.append(("rebuild",))
        self.ck.kick = lambda h, t, ls: self.kicked.extend(ls)
        self.frames = {}
        self.split_ok = True

        def rpc_json(method, params, timeout=5):
            self.rpc.append((method, params))
            if method == "pane.list":
                return {"panes": [{"id": f"P-{l}", "pixel_frame": {"width": w, "height": h}, "surface_ids": [f"S-{l}"]}
                                  for l, (w, h) in self.frames.items()]}
            if method == "surface.split":
                return {"surface_id": "S-new", "pane_id": "P-new"} if self.split_ok else None
            if method == "surface.create":
                return {"surface_id": "S-tab", "pane_id": params.get("pane_id")}
            return None
        self.ck.cmux_rpc_json = rpc_json
        self.rt = self.ck.runtime_dir("h", "t")
        (self.rt / "workspace").write_text("WS")

    def tearDown(self):
        self.tmp.cleanup()

    def write_state(self, st):
        p = self.ck.state_path("h", "t")
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(st))

    def surfaces(self, st, age=30):
        """Surface files as panes report them; `age` seconds old, so settled."""
        then = time.time() - age
        for p in [self.rt / "workspace"] if (self.rt / "workspace").exists() else []:
            os.utime(p, (then, then))
        for l in self.ck.leaves(st["tree"]):
            (self.rt / f"{l}.surface").write_text(f"S-{l}")
            os.utime(self.rt / f"{l}.surface", (then, then))


class Migration(Base):
    def test_each_old_preset_becomes_a_tree_with_its_sessions(self):
        for name, (count, _) in self.ck.LAYOUTS.items():
            slots = ["a", "b", "c", "d"]
            self.write_state({"layout": name, "slots": slots, "active": count - 1})
            st = self.ck.load_state("h", "t")
            self.assertEqual(len(self.ck.leaves(st["tree"])), count, name)
            self.assertEqual(self.ck.slot_names(st), slots[:count], name)
            self.assertEqual(self.ck.sketch(st["tree"]), self.ck.LAYOUTS[name][1], name)
            self.assertEqual(self.ck.active_index(st), count - 1, name)
            self.assertNotIn("slots", st)

    def test_old_views_migrate_and_survive_a_save(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"], "view": "v2",
                          "views": [{"name": "v1", "layout": "single", "slots": ["x"]},
                                    {"name": "v2", "layout": "cols", "slots": ["a", "b"]}]})
        st = self.ck.load_state("h", "t")
        self.ck.save_state("h", "t", st)
        st = self.ck.load_state("h", "t")
        self.assertEqual(self.ck.slot_names(st), ["a", "b"])
        v1 = next(v for v in st["views"] if v["name"] == "v1")
        self.assertEqual([v1["sessions"].get(l) for l in self.ck.leaves(v1["tree"])], ["x"])
        all_leaves = [l for v in st["views"] for l in self.ck.leaves(v["tree"])]
        self.assertEqual(len(all_leaves), len(set(all_leaves)), "leaf ids are unique across views")


class TreeOps(Base):
    def test_remove_leaf_collapses_the_parent(self):
        t = self.ck.arrange("stack", ["p1", "p2", "p3"])
        self.assertEqual(self.ck.remove_leaf(t, "p2"), self.ck.tsplit("horizontal", {"leaf": "p1"}, {"leaf": "p3"}))
        self.assertIsNone(self.ck.remove_leaf({"leaf": "p1"}, "p1"))

    def test_layout_json_has_two_children_and_clamped_ratios(self):
        self.write_state({"layout": "grid", "slots": ["a", "b", "c", "d"]})
        st = self.ck.load_state("h", "t")
        st["tree"]["ratio"] = 0.99
        out = self.ck.build_layout("h", "t", st, native=True)

        def check(n):
            if "pane" in n:
                return 1
            self.assertEqual(len(n["children"]), 2)
            self.assertTrue(0.1 <= n["split"] <= 0.9)
            return check(n["children"][0]) + check(n["children"][1])
        self.assertEqual(check(out), 4)


class AutoPlace(Base):
    def state(self, layout, slots):
        self.write_state({"layout": layout, "slots": slots})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        return st

    def test_shown_session_is_focused_not_moved(self):
        st = self.state("cols", ["a", "b"])
        leaf = self.ck.auto_place("h", "t", "b")
        self.assertEqual(leaf, self.ck.leaves(st["tree"])[1])
        self.assertEqual(self.ck.slot_names(self.ck.load_state("h", "t")), ["a", "b"])

    def test_fills_an_empty_pane_first(self):
        self.state("stack", ["a", "", ""])
        self.ck.auto_place("h", "t", "z")
        self.assertEqual(self.ck.slot_names(self.ck.load_state("h", "t")), ["a", "z", ""])

    def test_splits_the_largest_pane_along_its_long_side(self):
        st = self.state("cols", ["a", "b"])
        l1, l2 = self.ck.leaves(st["tree"])
        self.frames = {l1: (400, 800), l2: (1400, 800)}
        new = self.ck.auto_place("h", "t", "z")
        st = self.ck.load_state("h", "t")
        self.assertEqual(self.ck.slot_names(st), ["a", "b", "z"])
        split = next(c for m, c in self.rpc if m == "surface.split")
        self.assertEqual(split["surface_id"], f"S-{l2}")
        self.assertEqual(split["direction"], "right")
        self.assertIn(f" slot {new} ", split["initial_command"] + " ")
        self.assertEqual((self.rt / f"{new}.surface").read_text(), "S-new")

    def test_tall_pane_splits_down(self):
        st = self.state("single", ["a"])
        self.frames = {self.ck.leaves(st["tree"])[0]: (600, 1300)}
        self.ck.auto_place("h", "t", "z")
        split = next(c for m, c in self.rpc if m == "surface.split")
        self.assertEqual(split["direction"], "down")

    def test_failed_split_is_rolled_back_and_falls_back_to_replacing(self):
        st = self.state("single", ["a"])
        self.frames = {self.ck.leaves(st["tree"])[0]: (900, 800)}
        self.split_ok = False
        self.ck.auto_place("h", "t", "z")
        st = self.ck.load_state("h", "t")
        self.assertEqual(self.ck.slot_names(st), ["z"])

    def test_at_the_limit_opens_a_tab_in_the_active_pane_and_closes_nothing(self):
        st = self.state("grid", ["a", "b", "c", "d"])
        ids = self.ck.leaves(st["tree"])
        st["active"] = ids[2]
        st["mru"] = [ids[2], ids[0], ids[3], ids[1]]
        self.ck.save_state("h", "t", st)
        self.frames = {l: (800, 600) for l in ids}
        new = self.ck.auto_place("h", "t", "z")
        st = self.ck.load_state("h", "t")
        self.assertEqual([st["sessions"].get(l) for l in ids + [new]], ["a", "b", "c", "d", "z"])
        self.assertEqual(self.ck.find_pane(st["tree"], new), self.ck.find_pane(st["tree"], ids[2]))
        create = next(c for m, c in self.rpc if m == "surface.create")
        self.assertEqual(create["pane_id"], f"P-{ids[2]}")

    def test_at_the_limit_falls_back_to_replacing_when_no_tab_opens(self):
        st = self.state("grid", ["a", "b", "c", "d"])
        ids = self.ck.leaves(st["tree"])
        st["active"] = "gone"
        st["mru"] = [ids[2], ids[0], ids[3], ids[1]]
        self.ck.save_state("h", "t", st)
        self.ck.auto_place("h", "t", "z")
        self.assertEqual(self.ck.slot_names(self.ck.load_state("h", "t")), ["a", "z", "c", "d"])


class DropTab(Base):
    def test_center_drop_adds_a_tab_and_keeps_the_old_session(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        l1, l2 = self.ck.leaves(st["tree"])
        self.frames = {l1: (800, 800), l2: (800, 800)}
        new = self.ck.add_tab("h", "t", l1, "c")
        st = self.ck.load_state("h", "t")
        self.assertEqual(st["tree"], self.ck.tsplit("horizontal", {"leaf": l1, "tabs": [new]}, {"leaf": l2}))
        self.assertEqual([st["sessions"].get(l) for l in (l1, l2, new)], ["a", "b", "c"])
        create = next(c for m, c in self.rpc if m == "surface.create")
        self.assertEqual(create["pane_id"], f"P-{l1}")
        self.assertIn(f"slot {new}", create["initial_command"])
        self.assertEqual(self.kicked, [])
        # the layout puts both tabs in one pane; closing the tab collapses it back
        right = self.ck.build_layout("h", "t", st, native=True)
        self.assertEqual(len(right["children"][0]["pane"]["surfaces"]), 2)
        self.assertEqual(self.ck.remove_leaf(st["tree"], l1),
                         self.ck.tsplit("horizontal", {"leaf": new}, {"leaf": l2}))

    def test_center_drop_of_a_session_already_in_that_pane_does_nothing(self):
        self.write_state({"layout": "single", "slots": ["a"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        (l1,) = self.ck.leaves(st["tree"])
        self.assertEqual(self.ck.add_tab("h", "t", l1, "a"), l1)
        self.assertFalse(any(m == "surface.create" for m, _ in self.rpc))


class Reconcile(Base):
    def tree_reply(self, layout, panes):
        return {"windows": [{"workspaces": [{"id": "WS", "layout": layout, "panes": panes}]}]}

    def test_closed_pane_collapses_and_ratios_are_adopted(self):
        self.write_state({"layout": "stack", "slots": ["a", "b", "c"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        l1, l2, l3 = self.ck.leaves(st["tree"])
        layout = {"direction": "horizontal", "split": 0.3,
                  "children": [{"pane": {"id": "P1"}}, {"pane": {"id": "P3"}}]}
        panes = [{"id": "P1", "surface_ids": [f"S-{l1}"], "selected_surface_id": f"S-{l1}", "focused": False},
                 {"id": "P3", "surface_ids": [f"S-{l3}"], "selected_surface_id": f"S-{l3}", "focused": True}]
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: self.tree_reply(layout, panes)
        self.assertTrue(self.ck.reconcile("h", "t"))
        st = self.ck.load_state("h", "t")
        self.assertEqual(st["tree"], self.ck.tsplit("horizontal", {"leaf": l1}, {"leaf": l3}, 0.3))
        self.assertEqual(self.ck.slot_names(st), ["a", "c"])
        self.assertEqual(st["active"], l3)

    def test_a_pane_with_two_tabs_stays_one_pane(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        l1, l2 = self.ck.leaves(st["tree"])
        layout = {"pane": {"id": "P1"}}
        panes = [{"id": "P1", "surface_ids": [f"S-{l1}", f"S-{l2}"], "selected_surface_id": f"S-{l2}", "focused": True}]
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: self.tree_reply(layout, panes)
        self.assertTrue(self.ck.reconcile("h", "t"))
        st = self.ck.load_state("h", "t")
        self.assertEqual(st["tree"], {"leaf": l1, "tabs": [l2]})
        self.assertEqual(self.ck.slot_names(st), ["a", "b"])

    def test_a_pane_split_a_moment_ago_survives_a_stale_tree(self):
        # The split's pane.focused event can trigger a reconcile before
        # system.tree lists the new surface; the new leaf must not be dropped.
        self.write_state({"layout": "cols", "slots": ["a", "b"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        l1, l2 = self.ck.leaves(st["tree"])
        (self.rt / f"{l2}.surface").write_text(f"S-{l2}")  # just split
        layout = {"pane": {"id": "P1"}}
        panes = [{"id": "P1", "surface_ids": [f"S-{l1}"], "selected_surface_id": f"S-{l1}", "focused": True}]
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: self.tree_reply(layout, panes)
        self.ck.reconcile("h", "t")
        self.assertEqual(self.ck.leaves(self.ck.load_state("h", "t")["tree"]), [l1, l2])
        self.assertFalse(self.ck.reconcile("h", "t"), "a second pass changes nothing")

    def test_panes_that_have_not_reported_yet_are_kept(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"]})
        st = self.ck.load_state("h", "t")
        l1, l2 = self.ck.leaves(st["tree"])
        (self.rt / f"{l1}.surface").write_text(f"S-{l1}")  # l2's slot has not started yet
        layout = {"pane": {"id": "P1"}}
        panes = [{"id": "P1", "surface_ids": [f"S-{l1}"], "selected_surface_id": f"S-{l1}"}]
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: self.tree_reply(layout, panes)
        self.ck.reconcile("h", "t")
        self.assertEqual(self.ck.leaves(self.ck.load_state("h", "t")["tree"]), [l1, l2])


    def test_an_app_restart_that_replaces_every_surface_keeps_the_layout(self):
        # cmux restores the workspace with new surface ids before the slots
        # report them; that is a restart, not the user closing every pane.
        self.write_state({"layout": "stack", "slots": ["a", "b", "c"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        before = self.ck.load_state("h", "t")["tree"]
        layout = {"direction": "horizontal", "split": 0.5,
                  "children": [{"pane": {"id": "Q1"}}, {"pane": {"id": "Q2"}}]}
        panes = [{"id": "Q1", "surface_ids": ["NEW-1"], "selected_surface_id": "NEW-1", "focused": True},
                 {"id": "Q2", "surface_ids": ["NEW-2"], "selected_surface_id": "NEW-2"}]
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: self.tree_reply(layout, panes)
        self.assertFalse(self.ck.reconcile("h", "t"))
        st = self.ck.load_state("h", "t")
        self.assertEqual(st["tree"], before)
        self.assertEqual(self.ck.slot_names(st), ["a", "b", "c"])

    def test_closing_the_last_pane_still_counts_when_others_are_live(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        l1, l2 = self.ck.leaves(st["tree"])
        layout = {"pane": {"id": "P1"}}
        panes = [{"id": "P1", "surface_ids": [f"S-{l1}"], "selected_surface_id": f"S-{l1}", "focused": True}]
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: self.tree_reply(layout, panes)
        self.assertTrue(self.ck.reconcile("h", "t"))
        self.assertEqual(self.ck.leaves(self.ck.load_state("h", "t")["tree"]), [l1])


class Views(Base):
    def test_same_shape_switch_reuses_panes_and_kicks_them(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"], "view": "v1",
                          "views": [{"name": "v1", "layout": "cols", "slots": ["a", "b"]},
                                    {"name": "v2", "layout": "cols", "slots": ["c", "a"]}]})
        before = self.ck.leaves(self.ck.load_state("h", "t")["tree"])
        self.ck.switch_view("h", "t", "v2")
        st = self.ck.load_state("h", "t")
        self.assertEqual(st["view"], "v2")
        self.assertEqual(self.ck.leaves(st["tree"]), before)
        self.assertEqual(self.ck.slot_names(st), ["c", "a"])
        self.assertEqual(sorted(self.kicked), sorted(before))
        self.assertNotIn(("rebuild",), self.rpc)

    def test_rename_keeps_the_view_current_and_rejects_taken_names(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"]})
        self.ck.switch_view("h", "t", "", create=True)  # "view 2", now current
        self.assertTrue(self.ck.rename_view("h", "t", "view 2", "  eval   runs "))
        st = self.ck.load_state("h", "t")
        self.assertEqual([v["name"] for v in st["views"]], ["view 1", "eval runs"])
        self.assertEqual(st["view"], "eval runs")
        self.assertFalse(self.ck.rename_view("h", "t", "eval runs", "view 1"))
        self.assertFalse(self.ck.rename_view("h", "t", "eval runs", "   "))
        self.assertFalse(self.ck.rename_view("h", "t", "missing", "x"))
        self.assertTrue(self.ck.rename_view("h", "t", "view 1", "main"))
        st = self.ck.load_state("h", "t")
        self.assertEqual(st["view"], "eval runs")
        self.assertEqual(self.ck.slot_names(next(v for v in st["views"] if v["name"] == "main")), ["a", "b"])

    def test_different_shape_rebuilds(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"], "view": "v1",
                          "views": [{"name": "v1", "layout": "cols", "slots": ["a", "b"]},
                                    {"name": "v2", "layout": "grid", "slots": ["c", "d", "e", "f"]}]})
        self.ck.switch_view("h", "t", "v2")
        self.assertIn(("rebuild",), self.rpc)
        self.ck.switch_view("h", "t", "v1")
        self.assertEqual(self.ck.slot_names(self.ck.load_state("h", "t")), ["a", "b"])


if __name__ == "__main__":
    unittest.main()


class TreeTabs(Base):
    def test_three_tabs_recent_by_attach_and_hot_by_topic(self):
        s = lambda n, t: {"name": n, "windows": 1, "attached": False, "activity": t}
        now = 1_000_000
        tree = {"children": {"eval": {"children": {}, "sessions": [s("a", now - 10), s("b", now - 20)]}},
                "sessions": [s("c", now - 5)]}
        hot = {"children": {"d8 restart": {"children": {}, "sessions": [s("b", now - 20)]},
                            self.ck.UNGROUPED: {"children": {}, "sessions": [s("c", now - 5)]}}, "sessions": []}
        data = {"tree": tree, "hot": hot, "opened": {"b": now - 100, "c": now - 50}, "agents": {"a": "waiting"}}
        st = self.ck.load_state("h", "t")
        off = self.ck.tree_feed(data, st, now)  # Needs you is off unless COCKPIT_NEEDS_YOU=1
        self.assertFalse(any(r["name"] == "Needs you" for rows in off.values() for r in rows))
        self.assertIn("a", [r["name"] for r in off["all"] if r["kind"] == "session"])
        self.ck.NEEDS_YOU = True
        tabs = self.ck.tree_feed(data, st, now)
        sess = lambda rows: [r["name"] for r in rows if r["kind"] == "session" and r["anc"][:1] != [self.ck.PINNED]]
        self.assertEqual(sess(tabs["recent"]), ["c", "b"])  # opened within a day, newest first
        self.assertEqual(sess(tabs["all"]), ["a", "b", "c"])
        self.assertEqual(sess(tabs["hot"]), ["b", "c"])
        folders = [r["name"] for r in tabs["hot"] if r["kind"] == "folder" and not r.get("pinned")]
        self.assertEqual(folders, ["d8 restart", "Unsorted"])
        # Needs you is on top of every tab; hot folder paths don't collide with the folder tree's.
        for rows in tabs.values():
            self.assertEqual(rows[0]["name"], "Needs you")
        self.assertTrue(all(r["path"].startswith("h:") for r in tabs["hot"] if r["kind"] == "folder" and not r.get("pinned")))
        self.assertEqual(len({r["id"] for r in tabs["hot"]}), len(tabs["hot"]))


class ReviewFixes(Base):
    def test_switching_to_a_view_with_more_tabs_rebuilds_instead_of_crashing(self):
        ck = self.ck
        self.assertNotEqual(ck.shape({"leaf": "p1"}), ck.shape({"leaf": "p3", "tabs": ["p4"]}))
        self.write_state({"layout": "single", "slots": ["a"]})
        st = ck.load_state("h", "t")
        st["views"].append({"name": "tabs", "tree": {"leaf": "p3", "tabs": ["p4"]},
                            "sessions": {"p3": "b", "p4": "c"}, "active": "p3", "mru": []})
        ck.save_state("h", "t", st)
        st = ck.switch_view("h", "t", "tabs")
        self.assertEqual(st["tree"], {"leaf": "p3", "tabs": ["p4"]})
        self.assertIn(("rebuild",), self.rpc)

    def test_sketch_and_split_budget_count_panes_not_tabs(self):
        ck = self.ck
        cols = ck.tsplit("horizontal", {"leaf": "p1", "tabs": ["p3"]}, {"leaf": "p2"})
        self.assertEqual(ck.sketch(cols), ck.sketch(ck.tsplit("horizontal", {"leaf": "p1"}, {"leaf": "p2"})))
        self.assertEqual(ck.panes(cols), ["p1", "p2"])

    def test_focused_pane_makes_its_selected_tab_active(self):
        self.write_state({"layout": "single", "slots": ["a"]})
        st = self.ck.load_state("h", "t")
        (l1,) = self.ck.leaves(st["tree"])
        st["tree"] = {"leaf": l1, "tabs": ["p9"]}
        st["sessions"]["p9"] = "b"
        self.ck.save_state("h", "t", st)
        self.surfaces(st)
        (self.rt / "p9.surface").write_text("S-p9")
        panes = [{"id": "P1", "surface_ids": [f"S-{l1}", "S-p9"], "selected_surface_id": "S-p9", "focused": True}]
        reply = {"windows": [{"workspaces": [{"id": "WS", "layout": {"pane": {"id": "P1"}}, "panes": panes}]}]}
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: reply
        self.ck.reconcile("h", "t")
        self.assertEqual(self.ck.load_state("h", "t")["active"], "p9")

    def test_failed_tab_puts_the_moved_session_back(self):
        self.write_state({"layout": "cols", "slots": ["a", "c"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        l1, l2 = self.ck.leaves(st["tree"])
        self.frames = {l1: (800, 800), l2: (800, 800)}
        real = self.ck.cmux_rpc_json
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: None if m == "surface.create" else real(m, p, timeout)
        self.assertIsNone(self.ck.add_tab("h", "t", l1, "c"))
        st = self.ck.load_state("h", "t")
        self.assertEqual(st["sessions"].get(l2), "c")
        self.assertEqual(self.ck.leaves(st["tree"]), [l1, l2])

    def test_rename_strips_lone_surrogates_and_control_characters(self):
        self.write_state({"layout": "single", "slots": ["a"]})
        self.assertTrue(self.ck.rename_view("h", "t", "view 1", "a\ud83d\u0001b"))
        self.assertEqual(self.ck.load_state("h", "t")["view"], "ab")


class NotifierTests(Base):
    def setUp(self):
        super().setUp()
        self.calls = []
        self.ck.cmux = lambda *a, timeout=10, check=False: (self.calls.append(a), type(
            "R", (), {"returncode": 0, "stdout": '{"id": "N-%d"}' % len(self.calls)})())[1]
        self.ck.cmux_bg = lambda *a: self.calls.append(a)
        real_thread = self.ck.threading.Thread
        self.addCleanup(setattr, self.ck.threading, "Thread", real_thread)
        self.ck.threading.Thread = lambda target, args=(), daemon=None, kwargs=None: type(
            "T", (), {"start": lambda self_: target(*args)})()

    def make(self):
        return self.ck.Notifier(self.rt / "notified.json", self.rt / "lock")

    def posts(self):
        return [a for a in self.calls if a[0] == "notify"]

    def dismissals(self):
        return [a for a in self.calls if a[0] == "dismiss-notification"]

    def test_posts_once_survives_empty_snapshot_and_withdraws_on_move(self):
        n = self.make()
        n.update({"A": "working"}, {}, {}, set(), "WS", {})
        n.update({"A": "waiting"}, {}, {"A": "line1\nAllow edit?"}, set(), "WS", {"A": "S1"})
        self.assertEqual(len(self.posts()), 1)
        self.assertIn("Allow edit?", self.posts()[0])
        self.assertIn("S1", self.posts()[0])
        n.update({}, {}, {}, set(), "WS", {})  # tmux hiccup
        n.update({"A": "waiting"}, {}, {}, set(), "WS", {})
        self.assertEqual(len(self.posts()), 1)
        self.assertEqual(self.dismissals(), [])
        n.update({"A": "working"}, {}, {}, set(), "WS", {})
        self.assertEqual(len(self.dismissals()), 1)

    def test_restarted_feeder_can_still_withdraw(self):
        n = self.make()
        n.update({"A": "working"}, {}, {}, set(), "WS", {})
        n.update({"A": "waiting"}, {}, {}, set(), "WS", {})
        n2 = self.make()  # new process, but n still holds the lock in this test; release it
        import os as _os
        _os.close(n.owner)
        n2.update({"A": "waiting"}, {}, {}, set(), "WS", {})
        n2.update({"A": "working"}, {}, {}, set(), "WS", {})
        self.assertEqual(len(self.posts()), 1)
        self.assertEqual(len(self.dismissals()), 1)

    def test_finished_survives_a_reconnect_but_clears_on_attach(self):
        n = self.make()
        n.update({"A": "working"}, {}, {}, set(), "WS", {})
        n.update({"A": "done"}, {}, {}, set(), "WS", {})
        n.update({"A": "idle"}, {}, {}, set(), "WS", {})  # reconnect forgot unread state
        self.assertEqual(self.dismissals(), [])
        n.update({"A": "idle"}, {}, {}, {"A"}, "WS", {})
        self.assertEqual(len(self.dismissals()), 1)

    def test_second_feeder_on_the_host_stays_quiet(self):
        a, b = self.make(), self.make()
        for n in (a, b):
            n.update({"A": "working"}, {}, {}, set(), "WS", {})
        for n in (a, b):
            n.update({"A": "waiting"}, {}, {}, set(), "WS", {})
        self.assertEqual(len(self.posts()), 1)

    def test_ignored_session_is_withdrawn(self):
        n = self.make()
        n.update({"A": "working"}, {}, {}, set(), "WS", {})
        n.update({"A": "waiting"}, {}, {}, set(), "WS", {})
        n.update({"A": "waiting"}, {"A": "waiting"}, {}, set(), "WS", {})
        self.assertEqual(len(self.dismissals()), 1)


class FeedSize(Base):
    def test_previews_are_trimmed_and_floats_quantized(self):
        long = "\n".join(f"line {i} " + "x" * 300 for i in range(12)) + "\n\n"
        out = self.ck.trim_previews({"a": long, "b": "  \n "})
        self.assertEqual(list(out), ["a"])
        self.assertEqual(len(out["a"].splitlines()), 4)
        self.assertTrue(out["a"].startswith("line 8 "))
        self.assertTrue(all(len(r) <= 100 for r in out["a"].splitlines()))
        self.assertEqual(self.ck.quantize({"cpu": 0.177302, "n": [0.5049, 3], "t": "x"}),
                         {"cpu": 0.18, "n": [0.5, 3], "t": "x"})

    def test_ages_step_by_five_minutes(self):
        self.assertEqual([self.ck.age(s) for s in (0, 299, 300, 599, 3599, 3600, 90000)],
                         ["now", "now", "5m", "5m", "55m", "1h", "1d"])

    def test_ages_are_whole_numbers_when_the_host_clock_is_fractional(self):
        self.assertEqual([self.ck.age(s) for s in (50400.7, 90000.25, 599.9)], ["14h", "1d", "5m"])


class Appearance(Base):
    def test_sidebar_font_size_sets_the_scale(self):
        cfg = Path(self.tmp.name) / "config.ghostty"
        cfg.write_text("sidebar-font-size = 19\nfont-size = 14\n# sidebar-font-size = 11\nsidebar-font-size = 15\n")
        self.assertEqual(self.ck.sidebar_font_scale(cfg), round(15 / 12.5, 3))
        cfg.write_text("sidebar-font-size = 99\n")
        self.assertEqual(self.ck.sidebar_font_scale(cfg), round(20 / 12.5, 3))
        self.assertEqual(self.ck.sidebar_font_scale(Path(self.tmp.name) / "missing"), 1.0)

    def test_dev_build_gets_its_own_copy_of_the_release_config(self):
        root = Path(self.tmp.name) / "support"
        (root / "com.cmuxterm.app").mkdir(parents=True)
        (root / "com.cmuxterm.app" / "config.ghostty").write_text("keybind = shift+enter=text:\\x1b\\r\n")
        self.ck.APP_SUPPORT = root
        self.assertEqual(self.ck.ghostty_config_path("com.example.dev"), root / "com.cmuxterm.app" / "config.ghostty")
        self.ck.own_ghostty_config("com.example.dev")
        self.assertIn("shift+enter", (root / "com.example.dev" / "config.ghostty").read_text())
        self.assertEqual(self.ck.ghostty_config_path("com.example.dev"), root / "com.example.dev" / "config.ghostty")
        self.ck.own_ghostty_config("com.cmuxterm.app")  # the release app is never copied onto itself
        self.assertFalse((root / "com.cmuxterm.app" / "com.cmuxterm.app").exists())


class DefaultTerminal(Base):
    def test_new_terminal_reuses_the_shared_master_without_becoming_one(self):
        # A fresh connection costs ~1.5s through the proxy; a session over the
        # feeder's master opens at once (and still gets window resizes).
        # ControlMaster=no: use the master if it is up, else connect directly,
        # so an interactive terminal never owns the shared connection.
        argv = shlex.split(self.ck.host_shell_command("dev02"))
        self.assertEqual(argv[:2], ["env", "TERM=xterm-256color"])
        self.assertIn("-tt", argv)
        self.assertEqual(argv[-1], "dev02")
        self.assertIn("ControlMaster=no", argv)
        self.assertTrue(any(a.startswith("ControlPath=") and a != "ControlPath=none" for a in argv))
        self.assertFalse(any(a.startswith("ControlPersist") for a in argv))

    def test_background_streams_keep_the_shared_master(self):
        argv = self.ck.ssh_cmd("dev02")
        self.assertIn("-T", argv)
        self.assertTrue(any(a.startswith("ControlPath=") and a != "ControlPath=none" for a in argv))

    def test_only_ensure_master_creates_the_master(self):
        # After a drop, every stream and pane reconnects at once. If any of them
        # may become the master (ControlMaster=auto) the losers print
        # "ControlSocket ... already exists, disabling multiplexing" into the
        # pane and leave a stray unmultiplexed connection behind.
        self.assertIn("ControlMaster=no", self.ck.ssh_cmd("dev02"))
        checks, started = [], []
        import subprocess
        def run_ssh(argv, timeout, **kw):
            checks.append(argv)
            return subprocess.CompletedProcess(argv, 0 if started else 255, b"", b"")
        class P:
            def __init__(self, argv, **kw):
                started.append((argv, kw))
                self.pid = 0
            def wait(self, timeout=None):
                return 0
        self.ck.run_ssh = run_ssh
        orig = self.ck.subprocess.Popen
        self.addCleanup(setattr, self.ck.subprocess, "Popen", orig)
        self.ck.subprocess.Popen = P
        self.ck.CM_DIR = Path(self.tmp.name) / "cm"
        self.assertTrue(self.ck.ensure_master("dev02"))
        argv, kw = started[0]
        self.assertIn("ControlMaster=yes", argv)
        self.assertIn("ControlPersist=600", argv)
        self.assertEqual(kw.get("stderr"), subprocess.DEVNULL)  # never into the pane
        self.assertTrue(kw.get("start_new_session"))  # a stuck login can be killed with its proxy
        self.assertTrue((self.ck.CM_DIR / "dev02.lock").exists())  # one at a time across processes
        self.assertTrue(all(c[-3:] == ["-O", "check", "dev02"] for c in checks))

    def test_set_default_terminal_targets_the_workspace(self):
        calls = []
        orig = self.ck.cmux_rpc_json
        self.addCleanup(setattr, self.ck, "cmux_rpc_json", orig)
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: calls.append((m, p)) or {"ok": True}
        self.assertTrue(self.ck.set_default_terminal("WS", "dev02"))
        self.assertEqual(calls[0][0], "workspace.set_default_terminal_command")
        self.assertEqual(calls[0][1]["workspace_id"], "WS")
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: None
        self.assertFalse(self.ck.set_default_terminal("WS", "dev02"))


class SlotSize(Base):
    """ssh does not reliably carry pane resizes to the remote tty (a
    long-lived ControlMaster stops relaying them), so each slot pushes its
    own size to the pty its tmux client runs on."""

    def test_attach_command_marks_the_client(self):
        cmd = self.ck.slot_remote_command("env-reinvent", False, "s123")
        self.assertIn("BMUX_SLOT=s123", cmd)
        self.assertIn("tmux -u attach-session -t '=env-reinvent'", cmd)
        self.assertIn("exec ", cmd)  # tmux is the process that carries the marker
        self.assertIn("a b'c", shlex.split(self.ck.slot_remote_command("a b'c", True, "s1")))  # quoted for the remote shell

    def test_size_script_sets_only_the_marked_clients_tty(self):
        sh = self.ck.slot_size_script("s123", 40, 120)
        self.assertIn("BMUX_SLOT=s123", sh)
        self.assertIn("stty -F", sh)
        self.assertIn("rows 40 cols 120", sh)
        with self.assertRaises(ValueError):
            self.ck.slot_size_script("s1; rm -rf ~", 40, 120)

    def test_sync_pushes_on_change_and_retries_a_failed_push(self):
        pushed = []
        results = [False, True, True]
        sync = self.ck.SlotSizeSync(lambda rows, cols: pushed.append((rows, cols)) or results.pop(0))
        sync.tick((40, 120), now=0)
        self.assertEqual(pushed, [(40, 120)])       # failed: try again later
        sync.tick((40, 120), now=0.2)
        self.assertEqual(len(pushed), 1)             # not before the retry delay
        sync.tick((40, 120), now=3)
        self.assertEqual(len(pushed), 2)             # retried, succeeded
        sync.tick((40, 120), now=10)
        self.assertEqual(len(pushed), 2)             # unchanged: nothing to do
        sync.tick((41, 120), now=11)
        self.assertEqual(pushed[-1], (41, 120))


class SshHangs(Base):
    """An ssh that can't use the master connects through a ProxyCommand
    (wssh). When ssh dies the proxy lives on holding ssh's pipes, so anything
    waiting for those pipes to close waits forever: a feeder thread hung
    while holding the master lock, streams stopped reconnecting, and the
    proxies piled up by the hundred."""

    def test_run_ssh_times_out_even_when_a_child_keeps_the_pipes(self):
        import subprocess
        t = time.time()
        with self.assertRaises(subprocess.TimeoutExpired):
            self.ck.run_ssh(["sh", "-c", "sleep 31.7 & sleep 31.7"], timeout=1)
        self.assertLess(time.time() - t, 5)
        time.sleep(0.3)
        left = subprocess.run(["pgrep", "-f", "sleep 31.7"], capture_output=True, text=True).stdout.split()
        self.assertEqual(left, [])  # the whole group is gone, proxy included

    def test_run_ssh_returns_output_and_takes_input(self):
        r = self.ck.run_ssh(["sh", "-c", "cat; echo done; exit 3"], timeout=5, input=b"hi ")
        self.assertEqual((r.returncode, r.stdout), (3, b"hi done\n"))

    def test_stream_reconnects_when_a_leftover_child_keeps_its_pipes(self):
        self.ck.ssh_cmd = lambda host, tty_=False: ["sh", "-c", 'echo \'{"n": 1}\'; (sleep 31.9) & exit 0']
        self.ck.remote_python = lambda mode, *a: "x"
        st = self.ck.Stream("h", "tree")
        self.assertEqual(st.q.get(timeout=5), {"n": 1})
        deadline = time.time() + 6
        while st.reconnects == 0 and time.time() < deadline:
            time.sleep(0.1)
        self.assertGreater(st.reconnects, 0)
        import subprocess
        subprocess.run(["pkill", "-f", "sleep 31.9"])


class AskFind(Base):
    def test_clean_query_strips_control_chars_and_caps(self):
        self.assertEqual(self.ck.clean_query("  swe\n\x1b[2J  data\t"), "swe [2J data")
        self.assertEqual(self.ck.clean_query("a\ud800b"), "ab")
        self.assertEqual(len(self.ck.clean_query("x" * 500)), 200)
        self.assertEqual(self.ck.clean_query(None), "")

    def test_parse_find_result_keeps_rank_and_known_sessions(self):
        known = {"swe-c", "swe-basic", "synthetic-data"}
        res = {"id": "r1", "matches": [
            {"session": "synthetic-data", "why": "data gen"},
            {"session": "ghost", "why": "not a session"},
            {"session": "swe-c", "why": "x" * 300},
            {"session": "synthetic-data", "why": "dup"},
            "junk",
        ]}
        got = self.ck.parse_find_result(res, "r1", known)
        self.assertEqual([m["session"] for m in got], ["synthetic-data", "swe-c"])
        self.assertEqual(got[0]["why"], "data gen")
        self.assertLessEqual(len(got[1]["why"]), 80)

    def test_parse_find_result_ignores_other_requests(self):
        self.assertIsNone(self.ck.parse_find_result({"id": "old", "matches": []}, "r1", set()))
        self.assertIsNone(self.ck.parse_find_result(None, "r1", set()))
        self.assertIsNone(self.ck.parse_find_result({"id": "r1", "matches": "nope"}, "r1", set()))
        self.assertEqual(self.ck.parse_find_result({"id": "r1", "matches": []}, "r1", set()), [])
        many = {"id": "r1", "matches": [{"session": f"s{i}", "why": ""} for i in range(20)]}
        self.assertEqual(len(self.ck.parse_find_result(many, "r1", {f"s{i}" for i in range(20)})), 8)


class FindScreen(Base):
    def parse(self, text):
        src = self.ck.REMOTE
        i, j = src.index("FIND_LINE = re.compile("), src.index("def find_answer(")
        ns = {"re": __import__("re")}
        exec(src[i:j], ns)
        return ns["parse_find_screen"](text)

    def test_accepts_doc_keys(self):
        a = self.parse("BMUXFIND abcd1234 1 ephy:rynpCGbKM3ET - funnel board\nBMUXFIND abcd1234 END\n")
        self.assertEqual(a["matches"][0]["session"], "ephy:rynpCGbKM3ET")

    def test_reads_latest_complete_answer_in_rank_order(self):
        screen = "\n".join([
            "> [bmux find] ... `BMUXFIND 0123abcd <rank> <session name> - <why>`, then `BMUXFIND 0123abcd END` (just",
            "⏺ BMUXFIND 0123abcd 2 swe-c - SWE env",
            "  BMUXFIND 0123abcd 1 synthetic-data — data generation",
            "  `BMUXFIND 0123abcd END`",
            "> next query",
            "⏺ BMUXFIND 89abcdef 1 swe-basic - still typing",
        ])
        a = self.parse(screen)
        self.assertEqual(a["id"], "0123abcd")
        self.assertEqual([m["session"] for m in a["matches"]], ["synthetic-data", "swe-c"])
        self.assertEqual(a["matches"][0]["why"], "data generation")

    def test_no_answer_until_end(self):
        self.assertIsNone(self.parse("BMUXFIND 0123abcd 1 swe-c - x"))
        self.assertEqual(self.parse("BMUXFIND 0123abcd END")["matches"], [])


class Docs(Base):
    DOCS = [
        {"key": "ephy:a", "url": "https://ephy.amazon.dev/a/x", "title": "IRSA steps", "summary": "setup",
         "tags": "IRSA envforge", "project": "misc", "cluster": "envforge", "system": "ephy", "tmux": "synthetic-data", "ts": 200},
        {"key": "ephy:b", "url": "https://ephy.amazon.dev/b/y", "title": "Board", "summary": "", "tags": "",
         "project": "hub", "cluster": "boards", "system": "ephy", "tmux": "", "ts": 300},
        {"key": "pippin:c", "url": "https://pippin.amazon.dev/docs/c", "title": "Design", "summary": "", "tags": "",
         "project": "hub", "cluster": "boards", "system": "pippin", "tmux": "", "ts": 100},
    ]

    def test_docs_rows_group_by_project_then_topic_newest_first(self):
        rows = self.ck.docs_rows(self.DOCS, now=400)
        shape = [(r["kind"], r.get("name"), r["level"]) for r in rows]
        self.assertEqual(shape, [
            ("folder", "hub", 0), ("folder", "boards", 1), ("doc", "Board", 2), ("doc", "Design", 2),
            ("folder", "misc", 0), ("folder", "envforge", 1), ("doc", "IRSA steps", 2),
        ])
        board = rows[2]
        self.assertEqual(board["url"], "https://ephy.amazon.dev/b/y")
        self.assertEqual(board["anc"], ["d:hub", "d:hub/boards"])
        self.assertEqual(rows[0]["count"], 2)

    def test_docs_feed_fits_its_byte_budget_by_dropping_the_oldest(self):
        many = [dict(self.DOCS[0], key=f"ephy:{i}", url=f"https://ephy.amazon.dev/{i}/x",
                     title="\u6807\u9898" * 60, summary="\u6458\u8981" * 80, ts=i) for i in range(400)]
        feed = self.ck.docs_feed(many, now=1000, budget=60_000)
        self.assertLessEqual(self.ck.feed_bytes(feed), 60_000)
        kept = [r for r in feed["rows"] if r["kind"] == "doc"]
        self.assertTrue(kept)
        self.assertEqual(max(int(r["id"].split(":")[-1]) for r in kept), 399)  # newest kept
        self.assertLess(len(kept), 400)
        self.assertEqual(feed["dropped"], 400 - len(kept))

    def test_docs_feed_has_a_revision_that_follows_its_rows(self):
        a = self.ck.docs_feed(self.DOCS, now=400)
        self.assertEqual(a["rev"], self.ck.docs_feed(self.DOCS, now=400)["rev"])
        self.assertNotEqual(a["rev"], self.ck.docs_feed(self.DOCS[:2], now=400)["rev"])
        doc = next(r for r in a["rows"] if r["kind"] == "doc")
        self.assertIsInstance(doc["ts"], int)  # the sidebar ranks search results by recency

    def test_doc_find_results_keep_known_docs_only(self):
        res = {"id": "abcd1234", "matches": [{"session": "ephy:b", "why": "board"},
                                             {"session": "ephy:zzz", "why": "made up"}]}
        got = self.ck.parse_find_result(res, "abcd1234", {"ephy:a", "ephy:b"})
        self.assertEqual(got, [{"session": "ephy:b", "why": "board"}])

    def test_docs_feed_without_an_index_says_so(self):
        self.assertEqual(self.ck.docs_feed(None, now=1)["rows"], [])
        self.assertFalse(self.ck.docs_feed(None, now=1)["has"])
        self.assertTrue(self.ck.docs_feed([], now=1)["has"])

    def test_feed_bytes_counts_like_cmux(self):
        # cmux measures JSONSerialization output: UTF-8, with "/" escaped.
        self.assertEqual(self.ck.feed_bytes({"u": "a/b"}), len('{"u":"a\\/b"}'))
        self.assertEqual(self.ck.feed_bytes({"t": "\u4e2d"}), len('{"t":""}') + 3)

    def test_doc_urls_must_be_https_on_known_hosts(self):
        ok = self.ck.doc_url_ok
        self.assertTrue(ok("https://ephy.amazon.dev/a/x"))
        self.assertTrue(ok("https://pippin.amazon.dev/docs/c"))
        self.assertTrue(ok("https://htmlbin.beta.harmony.a2z.com/u/x"))
        self.assertFalse(ok("http://ephy.amazon.dev/a"))
        self.assertFalse(ok("https://evil.example.com/ephy.amazon.dev"))
        self.assertFalse(ok("file:///etc/passwd"))
        self.assertFalse(ok("javascript:alert(1)"))

    OPENED = [
        {"key": "ephy:a", "url": "https://ephy.amazon.dev/a/x", "title": "A", "project": "p", "cluster": "c",
         "system": "ephy", "ts": 500, "created": 100, "opened": 900, "opens30": 5, "opens90": 9},
        {"key": "ephy:b", "url": "https://ephy.amazon.dev/b/y", "title": "B", "project": "p", "cluster": "c",
         "system": "ephy", "ts": 600, "created": 300, "opened": 950, "opens30": 1, "opens90": 1},
        {"key": "ephy:c", "url": "https://ephy.amazon.dev/c/z", "title": "C", "project": "p", "cluster": "c",
         "system": "ephy", "ts": 700, "created": 700, "opened": None, "opens30": 0, "opens90": 0},
        {"key": "ephy:d", "url": "https://ephy.amazon.dev/d/w", "title": "D", "project": "p", "cluster": "c",
         "system": "ephy", "ts": 200, "created": 50, "opened": 800, "opens30": 5, "opens90": 12},
    ]

    def test_docs_feed_has_recent_new_and_popular_tabs(self):
        f = self.ck.docs_feed(self.OPENED, now=1000)
        names = lambda k: [r["name"] for r in f[k]]
        self.assertEqual(names("recent"), ["B", "A", "D"])     # last opened first; never-opened left out
        self.assertEqual(names("new"), ["C", "B", "A", "D"])   # created, newest first
        self.assertEqual(names("popular"), ["D", "A"])         # 2+ opens in 30d; ties by 90d
        self.assertEqual(f["recent"][0]["age"], "now")         # age since you opened it
        self.assertEqual(f["popular"][0]["age"], "5\u00d7")   # opens in the last 30 days
        for k in ("recent", "new", "popular"):
            self.assertTrue(all(r["kind"] == "doc" and r["level"] == 0 and r["anc"] == [] for r in f[k]))
        self.assertEqual(f["recent"][0]["id"], "doc:ephy:b")   # same ids as the All tree

    def test_docs_feed_tab_lists_are_capped(self):
        many = [dict(self.OPENED[0], key=f"ephy:{i}", url=f"https://ephy.amazon.dev/{i}/x", opened=i, created=i)
                for i in range(300)]
        f = self.ck.docs_feed(many, now=1000)
        self.assertEqual(len(f["recent"]), self.ck.DOC_TAB_MAX)
        self.assertEqual(f["recent"][0]["id"], "doc:ephy:299")

    def test_docs_feed_lists_a_page_once_when_it_has_two_keys(self):
        two = [dict(self.OPENED[0], key="htmlbin:https://htmlbin.beta.harmony.a2z.com/u/x",
                    url="https://htmlbin.beta.harmony.a2z.com/u/x", system="htmlbin"),
               dict(self.OPENED[0], key="htmlbin:u/x", url="https://htmlbin.beta.harmony.a2z.com/u/x",
                    system="htmlbin")]
        f = self.ck.docs_feed(two, now=1000)
        self.assertEqual(len(f["recent"]), 1)
        self.assertEqual(len([r for r in f["rows"] if r["kind"] == "doc"]), 1)

    def test_docs_feed_keeps_the_tabs_when_the_tree_is_trimmed(self):
        many = [dict(self.OPENED[0], key=f"ephy:{i}", url=f"https://ephy.amazon.dev/{i}/x",
                     title="\u6807\u9898" * 60, summary="\u6458\u8981" * 80, ts=i, opened=i) for i in range(400)]
        f = self.ck.docs_feed(many, now=1000, budget=120_000)
        self.assertLessEqual(self.ck.feed_bytes(f), 120_000)
        self.assertGreater(f["dropped"], 0)
        self.assertEqual(len(f["recent"]), self.ck.DOC_TAB_MAX)

    def test_a_doc_click_is_logged_for_the_open_history(self):
        self.ck.log_doc_click("h", "https://ephy.amazon.dev/a/x", "opendoc", now=123.5)
        self.ck.log_doc_click("h", "https://evil.example.com/x", "opendoc", now=124)
        lines = (self.ck.CONFIG_ROOT / "h" / "doc-clicks.jsonl").read_text().splitlines()
        self.assertEqual([json.loads(l) for l in lines],
                         [{"src": "bmux", "ts": 123.5, "url": "https://ephy.amazon.dev/a/x", "how": "opendoc"}])

    def test_open_history_shipping_moves_to_another_feeder_and_follows_clicks(self):
        import fcntl
        shipped = []
        self.ck.ship_doc_opens = lambda host, sent: shipped.append(host)
        self.ck.time.sleep = lambda s: None
        lock = self.ck.CONFIG_ROOT / "h" / "doc-opens.lock"
        lock.parent.mkdir(parents=True, exist_ok=True)
        other = open(lock, "w")
        fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)  # another tab's feeder ships
        st = {}
        self.ck.doc_opens_tick("h", st, now=1000)
        self.assertEqual(shipped, [])
        other.close()  # that feeder exits: this one takes over
        self.ck.doc_opens_tick("h", st, now=1005)
        self.assertEqual(shipped, ["h"])
        self.ck.doc_opens_tick("h", st, now=1010)
        self.assertEqual(shipped, ["h"])  # nothing new
        self.ck.log_doc_click("h", "https://ephy.amazon.dev/a/x", "openext", now=1011)  # a click in any tab
        self.ck.doc_opens_tick("h", st, now=1015)
        self.assertEqual(shipped, ["h", "h"])
        self.ck.doc_opens_tick("h", st, now=1015 + self.ck.DOC_OPENS_EVERY)
        self.assertEqual(len(shipped), 3)
        st["lock"].close()

    def test_chrome_doc_visits_keep_only_doc_opens(self):
        import sqlite3
        path = Path(self.tmp.name) / "History"
        db = sqlite3.connect(path)
        db.executescript("CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT, title TEXT);"
                         "CREATE TABLE visits(id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER);")
        t = lambda epoch: int((epoch + 11644473600) * 1e6)
        urls = ["https://ephy.amazon.dev/abc/x#frag", "https://www.google.com/search?q=1",
                "https://pippin.amazon.dev/docs/p1?id_token=secret", "https://pippin.amazon.dev/docs/p2"]
        for i, u in enumerate(urls, 1):
            db.execute("INSERT INTO urls VALUES(?,?,?)", (i, u, "title"))
        db.executemany("INSERT INTO visits(url, visit_time, transition) VALUES(?,?,?)", [
            (1, t(1000), 0x30000006), (2, t(1001), 0), (3, t(1002), 1), (4, t(1003), 3),  # 3 = auto subframe
            (4, t(10), 1),  # older than the window
        ])
        db.commit()
        db.close()
        got = list(self.ck.chrome_doc_visits(path, days=1, now=87000))
        self.assertEqual(got, [{"src": "chrome:Default", "ts": 1000.0, "url": "https://ephy.amazon.dev/abc/x", "tr": 6}])

    def test_remote_load_docs_reads_open_history_from_the_als_view(self):
        import sqlite3
        src = self.ck.REMOTE
        i, j = src.index("ALS_HOME = "), src.index("def tree_loop(")
        home = Path(self.tmp.name)
        db = sqlite3.connect(home / "index.db")
        db.executescript("CREATE TABLE artifacts(key TEXT, system TEXT, url TEXT, title TEXT, raw_title TEXT, "
                         "summary TEXT, tags TEXT, project TEXT, folder TEXT, cluster TEXT, cwd TEXT, tmux TEXT, "
                         "created REAL, updated REAL, gone INTEGER);"
                         "CREATE TABLE doc_opens(key TEXT, opened REAL, opens_7d INT, opens_30d INT, opens_90d INT, opens_all INT);"
                         # als's real view: no cwd / tmux columns
                         "CREATE VIEW docs AS SELECT a.key, a.system, a.url, a.title, a.raw_title, a.summary, a.tags, "
                         "a.project, a.cluster, a.folder, a.created, a.updated, o.opened, "
                         "COALESCE(o.opens_30d, 0) AS opens_30d, COALESCE(o.opens_90d, 0) AS opens_90d "
                         "FROM artifacts a LEFT JOIN doc_opens o ON o.key = a.key WHERE a.gone = 0;")
        db.execute("INSERT INTO artifacts VALUES('ephy:old','ephy','https://ephy.amazon.dev/old/x','Old','', '', '[]',"
                   "'p','', 'c','', '', 10, 20, 0)")
        db.executemany("INSERT INTO artifacts VALUES(?,'ephy',?,?,'','','[]','p','','c','','',?,?,0)",
                       [(f"ephy:n{k}", f"https://ephy.amazon.dev/n{k}/x", f"N{k}", 100 + k, 200 + k) for k in range(5)])
        db.execute("INSERT INTO doc_opens VALUES('ephy:old', 999, 1, 3, 4, 4)")
        db.commit()
        db.close()
        ns = {"os": os, "sys": __import__("sys"), "json": json, "HOME": str(home)}
        os.environ["ARTIFACT_INDEX_HOME"] = str(home)
        try:
            exec(src[i:j].replace("DOCS_MAX = 400", "DOCS_MAX = 2"), ns)
            docs = ns["load_docs"]()
        finally:
            del os.environ["ARTIFACT_INDEX_HOME"]
        by = {d["key"]: d for d in docs}
        # the old page is outside the newest DOCS_MAX but was opened, so it comes along
        self.assertIn("ephy:old", by)
        self.assertEqual((by["ephy:old"]["opened"], by["ephy:old"]["opens30"], by["ephy:old"]["opens90"]), (999, 3, 4))
        self.assertEqual(by["ephy:old"]["created"], 10)
        self.assertIn("ephy:n4", by)
        self.assertIsNone(by["ephy:n4"]["opened"])

    def test_open_doc_adds_a_browser_tab_in_the_focused_pane(self):
        calls = []
        def rpc(m, p, timeout=5):
            calls.append((m, p))
            if m == "pane.list":
                return {"panes": [{"id": "P1", "focused": False}, {"id": "P2", "focused": True}]}
            return {"surface_id": "S"}
        self.ck.cmux_rpc_json = rpc
        self.assertTrue(self.ck.open_doc("h", "t", "https://ephy.amazon.dev/a/x"))
        m, p = calls[-1]
        self.assertEqual(m, "surface.create")
        self.assertEqual((p["pane_id"], p["type"], p["url"], p["workspace_id"]), ("P2", "browser", "https://ephy.amazon.dev/a/x", "WS"))
        self.assertFalse(self.ck.open_doc("h", "t", "https://evil.example.com/x"))


class FeedEvents(Base):
    """Sidebar clicks reach the feeder as events; after a sleep/wake the event
    stream can replay hours-old ones, which must never be applied again."""

    NOW = 1765352420.0  # 2026-12-10T07:40:20Z

    @staticmethod
    def iso(epoch):
        import datetime
        t = datetime.datetime.fromtimestamp(epoch, datetime.timezone.utc)
        return t.strftime("%Y-%m-%dT%H:%M:%S.") + f"{t.microsecond // 1000:03d}Z"

    def ev(self, seq, age, value=None, name="sidebar.feed.action", boot="01FD380A"):
        payload = {"key": "cockpit", "value": value} if value is not None else {}
        return {"type": "event", "name": name, "seq": seq, "boot_id": boot, "id": f"{boot}-{seq}",
                "occurred_at": self.iso(self.NOW - age), "payload": payload}

    def gate(self):
        return self.ck.FeedGate(clock=lambda: self.NOW)

    def test_replay_after_wake_is_dropped_and_a_fresh_click_passes(self):
        g = self.gate()
        stale = [self.ev(24391 + i, 6 * 3600 + i, v) for i, v in enumerate(
            ["put:env-reinvent", "put:envlake", "splitwith:right:env-reinvent", "slot:p73",
             "mode:docs", "doctab:new", "setopen:[]", "treeview:hot", "put:amazon-test"])]
        stale += [self.ev(21837, 3 * 86400, "put:89", boot="C55936BA")]
        stale += [self.ev(900 + i, 7200, name=n) for i, n in enumerate(("pane.closed", "surface.closed", "pane.focused"))]
        self.assertEqual([self.ck.feed_action(e) for e in stale if g.admit(e)], [])
        fresh = self.ev(865, 0.4, "put:env-reinvent")
        self.assertTrue(g.admit(fresh))
        self.assertEqual(self.ck.feed_action(fresh), "put:env-reinvent")

    def test_same_event_is_applied_once(self):
        g = self.gate()
        e = self.ev(10, 1, "put:a")
        self.assertTrue(g.admit(e))
        self.assertFalse(g.admit(dict(e)))
        # A reused seq after a sequence reset is a different event: its time differs.
        self.assertTrue(g.admit(self.ev(10, 0.5, "put:b")))

    def test_seen_set_stays_bounded(self):
        g = self.gate()
        for i in range(3 * self.ck.FEED_EVENT_SEEN_CAP):
            g.admit(self.ev(i, 1, "put:x"))
        self.assertLessEqual(len(g.seen), self.ck.FEED_EVENT_SEEN_CAP)

    def test_event_without_time_is_admitted(self):
        e = self.ev(1, 0, "put:a")
        del e["occurred_at"]
        self.assertTrue(self.gate().admit(e))

    def test_feed_action_maps_events(self):
        self.assertEqual(self.ck.feed_action(self.ev(1, 0, name="surface.closed")), "reconcile")
        drop = self.ev(2, 0, name="sidebar.pane_drop")
        drop["payload"] = {"sidebar": "cockpit", "payload": json.dumps({"session": "s", "leaf": "p1"}),
                           "surface_id": "S", "zone": "left"}
        self.assertEqual(json.loads(self.ck.feed_action(drop)[5:]),
                         {"session": "s", "leaf": "p1", "surface_id": "S", "zone": "left"})
        self.assertIsNone(self.ck.feed_action(self.ev(3, 0, {"x": 1})))
        other = self.ev(4, 0, "put:a")
        other["payload"]["key"] = "someone-else"
        self.assertIsNone(self.ck.feed_action(other))

    def test_feeder_stream_never_resumes_from_a_cursor(self):
        argv = self.ck.feeder_events_argv("/x/cmux")
        self.assertEqual(argv[:2], ["/x/cmux", "events"])
        self.assertNotIn("--reconnect", argv)
        self.assertFalse(any(a.startswith("--after") or a == "--cursor-file" for a in argv))
        for n in ("sidebar.feed.action", "sidebar.pane_drop", "pane.closed", "surface.closed", "pane.focused"):
            self.assertIn(n, argv)

    def test_reconcile_bursts_collapse(self):
        self.assertEqual(self.ck.coalesce_actions(["reconcile", "reconcile", "put:a", "reconcile", "reconcile"]),
                         ["reconcile", "put:a", "reconcile"])


class AgentStates(Base):
    """Remote Agents.poll: a finished session stays "done" while its slot is
    attached, and Claude's own ~/.claude/sessions/<pid>.json files take
    precedence over the screen."""

    def agents(self, panes, captures=None):
        import subprocess as sp
        src = self.ck.REMOTE
        i, j = src.index("PANE_FMT = "), src.index("PREVIEW_FMT = ")
        self.calls = []
        test = self

        def run(argv, **kw):
            test.calls.append(argv)
            if argv[:4] == ["tmux", "-u", "list-panes", "-a"]:
                out = "\n".join("\t".join(p) for p in test.panes)
            elif "capture-pane" in argv:
                out = (captures or {}).get(argv[argv.index("-t") + 1], "")
            else:
                out = ""
            return sp.CompletedProcess(argv, 0, out.encode(), b"")

        fake = type("SP", (), {"run": staticmethod(run), "CompletedProcess": sp.CompletedProcess})
        ns = {"re": __import__("re"), "os": __import__("os"), "json": json, "time": time,
              "subprocess": fake, "HOME": self.tmp.name}
        exec(src[i:j], ns)
        self.panes = panes
        self.sessions = Path(self.tmp.name) / ".claude" / "sessions"
        self.sessions.mkdir(parents=True, exist_ok=True)
        return ns["Agents"]()

    def write(self, pid, tmux, status, waiting=None, raw=None):
        d = {"pid": pid, "tmux": tmux, "status": status, "statusUpdatedAt": 1}
        if waiting:
            d["waitingFor"] = waiting
        (self.sessions / f"{pid}.json").write_text(raw if raw is not None else json.dumps(d))

    def test_done_survives_an_attached_slot(self):
        a = self.agents([("s1", "%1", "⠋ work", "1")])
        a.poll()
        self.panes = [("s1", "%1", "✳ idle", "1")]
        self.assertEqual(a.poll(), {"s1": "done"})
        self.assertEqual(a.poll(), {"s1": "done"})  # attached is not "looked at"
        self.assertIn("s1", a.done_at)
        self.panes = [("s1", "%1", "⠋ work", "1")]
        self.assertEqual(a.poll(), {"s1": "working"})
        self.assertNotIn("s1", a.done_at)

    def test_sessions_file_wins_over_the_screen_and_skips_its_capture(self):
        a = self.agents([("s1", "%5", "✳ idle", "1"), ("s2", "%6", "✳ idle", "0")])
        self.write(os.getpid(), "s1:@1.%5", "waiting", "permission prompt")
        self.assertEqual(a.poll(), {"s1": "waiting", "s2": "idle"})
        self.assertEqual(a.reason, {"s1": "permission prompt"})
        captured = [c[c.index("-t") + 1] for c in self.calls if "capture-pane" in c]
        self.assertEqual(captured, ["%6"])

    def test_busy_file_means_working(self):
        a = self.agents([("s1", "%5", "✳ idle", "0")])
        self.write(os.getpid(), "s1:@1.%5", "busy")
        self.assertEqual(a.poll(), {"s1": "working"})

    def test_dead_or_unknown_files_fall_back_to_the_screen(self):
        a = self.agents([("s1", "%5", "⠋ work", "0"), ("s2", "%6", "✳ idle", "0")])
        self.write(2 ** 22 + 12345, "s1:@1.%5", "idle")  # no such process
        self.write(os.getpid(), "s2:@2.%6", "shell")
        self.assertEqual(a.poll(), {"s1": "working", "s2": "idle"})

    def test_half_written_file_keeps_the_last_good_state(self):
        a = self.agents([("s1", "%5", "✳ idle", "0")])
        self.write(os.getpid(), "s1:@1.%5", "busy")
        self.assertEqual(a.poll(), {"s1": "working"})
        f = self.sessions / f"{os.getpid()}.json"
        f.write_text('{"pid": 1, "tmux": "s1:@1.%5", "sta')
        os.utime(f, (time.time() + 5, time.time() + 5))
        self.assertEqual(a.poll(), {"s1": "working"})


class DoneSeen(Base):
    """The feeder hides a "done" once you have looked at that session after it
    finished: focused its slot, or clicked it."""

    def test_done_is_hidden_after_a_look_and_shows_again_for_the_next_finish(self):
        eff = self.ck.effective_agents
        st = {}
        agents = {"a": "done", "b": "done", "c": "working"}
        done_at = {"a": 100.0, "b": 100.0}
        self.assertEqual(eff(agents, done_at, st), agents)
        self.ck.mark_seen(st, "a", 150.0)
        self.assertEqual(eff(agents, done_at, st), {"a": "idle", "b": "done", "c": "working"})
        self.assertEqual(eff(agents, {"a": 200.0, "b": 100.0}, st)["a"], "done")  # finished again later
        self.ck.mark_seen(st, "", 1.0)
        self.ck.mark_seen(st, None, 1.0)
        self.assertEqual(set(st["seenDone"]), {"a"})

    def test_seen_marks_are_bounded(self):
        st = {}
        for i in range(500):
            self.ck.mark_seen(st, f"s{i}", float(i))
        self.assertLessEqual(len(st["seenDone"]), self.ck.SEEN_DONE_CAP)
        self.assertIn("s499", st["seenDone"])

    def test_pane_focus_is_a_look(self):
        e = {"type": "event", "name": "pane.focused", "workspace_id": "WS", "payload": {}}
        self.assertEqual(self.ck.feed_action(e, workspace="WS"), "focus")
        self.assertEqual(self.ck.coalesce_actions(["focus", "focus", "put:a"]), ["focus", "put:a"])


class ReviewFixesDone(AgentStates):
    """Fixes from the review of done-until-looked and the sessions files."""

    def test_in_place_rewrite_with_trailing_bytes_reads_the_new_status(self):
        a = self.agents([("s1", "%5", "✳ idle", "0")])
        self.write(os.getpid(), "s1:@1.%5", "waiting", "permission prompt")
        self.assertEqual(a.poll(), {"s1": "waiting"})
        f = self.sessions / f"{os.getpid()}.json"
        new = json.dumps({"pid": os.getpid(), "tmux": "s1:@1.%5", "status": "busy"})
        f.write_text(new + '}, "waitingFor": "permission prompt"}')
        os.utime(f, (time.time() + 5, time.time() + 5))
        self.assertEqual(a.poll(), {"s1": "working"})

    def test_unparsable_file_is_retried_without_an_mtime_change(self):
        a = self.agents([("s1", "%5", "⠋ work", "0")])
        f = self.sessions / f"{os.getpid()}.json"
        f.write_text('{"pid": ')
        self.assertEqual(a.poll(), {"s1": "working"})
        st = os.stat(f)
        f.write_text(json.dumps({"pid": os.getpid(), "tmux": "s1:@1.%5", "status": "waiting"}))
        os.utime(f, (st.st_atime, st.st_mtime))  # same mtime (coarse clock)
        self.assertEqual(a.poll(), {"s1": "waiting"})

    def test_reused_pid_is_ignored(self):
        a = self.agents([("s1", "%5", "⠋ work", "0")])
        a.files.proc_start = lambda pid: "999"
        d = {"pid": os.getpid(), "tmux": "s1:@1.%5", "status": "idle", "procStart": "1"}
        (self.sessions / f"{os.getpid()}.json").write_text(json.dumps(d))
        self.assertEqual(a.poll(), {"s1": "working"})  # screen, not the dead session's file
        a.files.proc_start = lambda pid: "1"
        a.files.cache.clear()
        self.assertEqual(a.poll(), {"s1": "done"})  # the live session's file: working -> idle

    def test_two_files_on_one_pane_keep_the_more_urgent_state(self):
        a = self.agents([("s1", "%5", "✳ idle", "0")])
        for pid, status in ((os.getpid(), "idle"), (os.getppid(), "waiting")):
            (self.sessions / f"{pid}.json").write_text(json.dumps({"pid": pid, "tmux": "s1:@1.%5", "status": status}))
        self.assertEqual(a.poll(), {"s1": "waiting"})


class ReviewFixesFeeder(Base):
    def test_focus_counts_only_for_this_cockpit_workspace(self):
        e = {"type": "event", "name": "pane.focused", "workspace_id": "OTHER", "payload": {}}
        self.assertEqual(self.ck.feed_action(e, workspace="WS"), "reconcile")
        e["workspace_id"] = "WS"
        self.assertEqual(self.ck.feed_action(e, workspace="WS"), "focus")

    def test_look_target_is_the_session_just_shown(self):
        st = {"sessions": {"p1": "old", "p2": "b"}, "active": "p1"}
        t = self.ck.look_target
        self.assertEqual(t("put:new", st), "new")
        self.assertEqual(t("putin:p2:fresh", st), "fresh")
        self.assertEqual(t("splitwith:right:x", st), "x")
        self.assertEqual(t("drop:" + json.dumps({"session": "d"}), st), "d")
        self.assertEqual(t("slot:p2", st), "b")
        self.assertEqual(t("focus", st), "old")
        self.assertIsNone(t("refresh", st))

    def test_seen_marks_are_shared_by_every_tab_on_the_host(self):
        self.ck.record_look("h", "a", 150.0)
        self.assertEqual(self.ck.load_seen("h"), {"a": 150.0})
        shown = self.ck.effective_agents({"a": "done"}, {"a": 100.0}, {"seenDone": self.ck.load_seen("h")})
        self.assertEqual(shown, {"a": "idle"})
        self.assertEqual(self.ck.load_seen("other"), {})

    def test_a_look_withdraws_a_finished_notice_after_the_stream_restarted(self):
        posts = []
        n = self.ck.Notifier(Path(self.tmp.name) / "n.json", Path(self.tmp.name) / "n.lock")
        n._post = lambda name, a, args: n.posted.__setitem__(name, [a, "ID"])
        n._withdraw = lambda ids: posts.extend(i for i in ids if i)
        n.update({"A": "working"}, {}, {}, set(), "WS", {})
        n.update({"A": "done"}, {}, {}, set(), "WS", {})
        import threading
        for t in threading.enumerate():
            if t is not threading.current_thread() and t.daemon:
                t.join(0.2)
        n.update({"A": "idle"}, {}, {}, set(), "WS", {})  # remote restarted: unread forgotten
        self.assertEqual(posts, [])
        n.update({"A": "idle"}, {}, {}, {"A"}, "WS", {})  # you looked at it
        self.assertEqual(posts, ["ID"])


class NewAgentSession(Base):
    """Tab bar buttons "tmux + claude" / "tmux + codex": a fresh tmux session on
    the host, the agent started in its shell, opened as a tab in the pane."""

    def test_names_are_dated_and_unique(self):
        import datetime
        now = datetime.datetime(2026, 12, 11, 17, 5)
        name = self.ck.new_session_name
        self.assertEqual(name("claude", set(), now), "claude-1211-1705")
        self.assertEqual(name("codex", {"codex-1211-1705"}, now), "codex-1211-1705-2")
        self.assertEqual(name("codex", {"codex-1211-1705", "codex-1211-1705-2"}, now), "codex-1211-1705-3")

    def test_script_starts_the_agent_in_a_shell_that_outlives_it(self):
        s = self.ck.new_agent_script("claude-1211-1705", "claude")
        self.assertIn("tmux new-session -d -s 'claude-1211-1705'", s)
        # Quoted: on a zsh login shell a bare =word is a command lookup.
        self.assertIn("send-keys -t '=claude-1211-1705:' claude Enter", s)
        self.assertIn("&&", s)

    def test_only_known_agents_run(self):
        for bad in ("rm -rf ~", "claude; curl x", "", "bash"):
            with self.assertRaises(ValueError):
                self.ck.new_agent_script("x-1", bad)
        with self.assertRaises(ValueError):
            self.ck.new_agent_script("bad name;", "claude")

    def test_tree_session_names_walks_folders(self):
        tree = {"children": {"a": {"children": {}, "sessions": [{"name": "s1"}]}}, "sessions": [{"name": "s2"}]}
        self.assertEqual(self.ck.tree_session_names(tree), {"s1", "s2"})


class FollowRenames(Base):
    """Sessions are remembered by tmux's stable key (session_id@created), per
    name, host-wide: a rename in tmux moves every view's slot that shows the
    old name, instead of leaving it on a name that is gone (and offering to
    create an empty session under it)."""

    def follow(self, views, keys, ids):
        return self.ck.follow_renames(views, keys, ids)

    def test_renamed_session_moves_the_slot(self):
        keys = {}
        self.assertEqual(self.follow([{"L1": "claude-1"}], keys, {"claude-1": "$101@100"}), [{}])
        self.assertEqual(self.follow([{"L1": "claude-1"}], keys, {"rsi-project": "$101@100"}), [{"L1": "rsi-project"}])
        self.assertEqual(keys, {"rsi-project": "$101@100"})

    def test_hidden_views_follow_too(self):
        keys = {}
        self.follow([{"L1": "a"}, {"L7": "foo"}], keys, {"a": "$1@1", "foo": "$2@1"})
        self.assertEqual(self.follow([{"L1": "a"}, {"L7": "foo"}], keys, {"a": "$1@1", "rsi-foo": "$2@1"}),
                         [{}, {"L7": "rsi-foo"}])

    def test_the_key_wins_over_a_new_session_under_the_old_name(self):
        keys = {"a": "$1@1"}
        # a was renamed to b, then something created a fresh "a": the slot follows its session.
        self.assertEqual(self.follow([{"L1": "a"}], keys, {"a": "$9@5", "b": "$1@1"}), [{"L1": "b"}])

    def test_swapped_names_follow_their_sessions(self):
        keys = {"a": "$1@1", "b": "$2@1"}
        self.assertEqual(self.follow([{"L1": "a", "L2": "b"}], keys, {"b": "$1@1", "a": "$2@1"}),
                         [{"L1": "b", "L2": "a"}])

    def test_reassigned_or_reused_slots_never_jump(self):
        keys = {"a": "$1@1"}
        # A slot given a name that is not on the host (yet) stays on it; nothing is stored per slot.
        self.assertEqual(self.follow([{"L1": "newone"}, {"L1": "a"}], keys, {"a": "$1@1"}), [{}, {}])
        self.assertEqual(self.follow([{"L1": "gone"}], {}, {"other": "$1@5"}), [{}])

    def test_dead_keys_refresh_from_the_name_and_unused_names_are_forgotten(self):
        keys = {"a": "$1@5", "old": "$3@5"}
        # A tmux server restart reuses ids; the created time tells them apart.
        self.assertEqual(self.follow([{"L1": "a"}], keys, {"a": "$1@9", "x": "$3@5"}), [{}])
        self.assertEqual(keys, {"a": "$1@9"})


class RenameIds(Base):
    def test_a_failed_poll_does_not_wipe_the_memory(self):
        ids = self.ck.rename_ids
        self.assertIsNone(ids({"n": 3, "ids": {}}))  # list-sessions failed while sessions exist
        self.assertIsNone(ids({"n": 3}))  # an older host script
        self.assertIsNone(ids({"n": 3, "ids": "x"}))
        self.assertEqual(ids({"n": 0, "ids": {}}), {})  # really no sessions
        self.assertEqual(ids({"n": 1, "ids": {"a": "$1@1"}}), {"a": "$1@1"})


class StreamSurvivesBadBytes(Base):
    def test_a_cut_utf8_character_does_not_kill_the_stream(self):
        # A stream killed mid-character (restart, dropped link) leaves half a UTF-8
        # sequence at EOF; the reader must reconnect, not die for good.
        import os, time
        ck = self.ck
        saved = ck.ssh_cmd, ck.remote_python, ck.ssh_env
        ck.ssh_cmd = lambda host, **k: ["sh", "-c"]
        ck.remote_python = lambda mode, *a: "printf '{\"a\":1}\\n\\351'"
        ck.ssh_env = lambda: dict(os.environ)
        try:
            s = ck.Stream("h", "tree")
            got, deadline = [], time.time() + 8
            while len(got) < 2 and time.time() < deadline:
                try:
                    got.append(s.q.get(timeout=0.5))
                except Exception:
                    pass
            self.assertEqual(got, [{"a": 1}, {"a": 1}])  # it reconnected after the bad byte
        finally:
            ck.ssh_cmd, ck.remote_python, ck.ssh_env = saved


class StreamSurvivesAStrayProxy(Base):
    def test_a_detached_proxy_holding_stderr_does_not_freeze_the_stream(self):
        # wssh (ssh's ProxyCommand) puts itself in its own session, so killing
        # ssh's group leaves it alive holding ssh's stderr; reading stderr to EOF
        # then blocks forever and the stream never reconnects.
        import os, time
        ck = self.ck
        saved = ck.ssh_cmd, ck.remote_python, ck.ssh_env
        ck.ssh_cmd = lambda host, **k: ["sh", "-c"]
        ck.remote_python = lambda mode, *a: ("python3 -c 'import os,subprocess; "
                                              "subprocess.Popen([\"sleep\", \"20\"], start_new_session=True, "
                                              "stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)' ; "
                                              "printf '{\"a\":1}\\n'")
        ck.ssh_env = lambda: dict(os.environ)
        try:
            s = ck.Stream("h", "tree")
            got, deadline = [], time.time() + 10
            while len(got) < 2 and time.time() < deadline:
                try:
                    got.append(s.q.get(timeout=0.5))
                except Exception:
                    pass
            self.assertEqual(got, [{"a": 1}, {"a": 1}])  # it reconnected
        finally:
            ck.ssh_cmd, ck.remote_python, ck.ssh_env = saved


class TreeOfRows(Base):
    """tmux-tree.py's build_tree row shape changes over time (46e727ecda added session_created);
    the host must keep streaming with either shape instead of crashing the tree stream."""

    def tree_of(self):
        src = self.ck.REMOTE
        i, j = src.index("def tree_of("), src.index("def tree_loop(")
        ns = {}
        exec(src[i:j], ns)
        return ns["tree_of"]

    ROWS = [["a", "1", "0", "100", "50"], ["b", "2", "1", "200", "60"]]

    def test_new_five_field_build_tree(self):
        class Mod:
            @staticmethod
            def build_tree(rows, groups):
                return {"children": {}, "sessions": [{"name": n, "created": int(c)} for n, _w, _a, _t, c in rows]}
        t = self.tree_of()(Mod, self.ROWS, [])
        self.assertEqual([s["created"] for s in t["sessions"]], [50, 60])

    def test_old_four_field_build_tree(self):
        class Mod:
            @staticmethod
            def build_tree(rows, groups):
                return {"children": {}, "sessions": [{"name": n} for n, _w, _a, _t in rows]}
        t = self.tree_of()(Mod, self.ROWS, [])
        self.assertEqual([s["name"] for s in t["sessions"]], ["a", "b"])

    def test_broken_build_tree_falls_back_to_a_flat_list(self):
        class Mod:
            @staticmethod
            def build_tree(rows, groups):
                raise KeyError("boom")
        t = self.tree_of()(Mod, self.ROWS, [])
        self.assertEqual([s["name"] for s in t["sessions"]], ["a", "b"])
        self.assertEqual(t["sessions"][1], {"name": "b", "windows": 2, "attached": True, "activity": 200})
        self.assertEqual(self.tree_of()(None, self.ROWS, [])["sessions"][0]["name"], "a")


class CyclePanes(Base):
    """A shortcut steps the focus 1 -> 2 -> ... -> 1; a zoomed (full-window)
    pane hands its zoom to the next one instead of dropping back to the grid."""

    def panes(self, st, focused, zoomed=None):
        out = []
        for l in self.ck.leaves(st["tree"]):
            big = l == zoomed
            out.append({"id": f"P-{l}", "focused": l == focused, "surface_ids": [f"S-{l}"],
                        "pixel_frame": {"width": 400, "height": 300},
                        "cell_width_points": 10, "cell_height_points": 20,
                        "columns": 120 if big else 40, "rows": 40 if big else 15})
        return out

    def run_cycle(self, step, focused, zoomed=None):
        self.write_state({"layout": "grid", "slots": ["a", "b", "c", "d"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        order = self.ck.leaves(st["tree"])
        panes = self.panes(st, order[focused], zoomed and order[zoomed])
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: {"panes": panes} if m == "pane.list" else None
        calls, focused_on = [], []
        self.ck.cmux_rpc = lambda m, p, timeout=5: calls.append((m, p)) or True
        self.ck.focus_leaf = lambda h, t, leaf: focused_on.append(leaf)
        got = self.ck.cycle_panes("h", "t", step)
        return order, got, calls, focused_on

    def test_next_wraps_from_the_last_pane_to_the_first(self):
        order, got, calls, focused_on = self.run_cycle(1, 3)
        self.assertEqual(got, order[0])
        self.assertEqual(focused_on, [order[0]])
        self.assertEqual(calls, [])  # not zoomed: only the focus moves
        self.assertEqual(self.ck.load_state("h", "t")["active"], order[0])

    def test_prev_steps_back(self):
        order, got, _, _ = self.run_cycle(-1, 0)
        self.assertEqual(got, order[3])

    def test_zoom_moves_with_the_focus(self):
        order, got, calls, _ = self.run_cycle(1, 1, zoomed=1)
        self.assertEqual(got, order[2])
        self.assertEqual(calls, [("pane.zoom", {"surface_id": f"S-{order[2]}", "state": "on"})])


class ResizeWakesAtOnce(Base):
    """A pane resize (zoom) must reach the host now, not at the next poll."""

    def test_sigwinch_wakes_the_size_follower(self):
        import signal
        wake = self.ck.ResizeWake()
        old = signal.getsignal(signal.SIGWINCH)
        try:
            wake.install()
            t = time.time()
            os.kill(os.getpid(), signal.SIGWINCH)
            self.assertTrue(wake.wait(5))
            self.assertLess(time.time() - t, 1)
            self.assertFalse(wake.wait(0.05))  # consumed
        finally:
            signal.signal(signal.SIGWINCH, old)

    def test_a_failed_push_is_retried_quickly(self):
        self.assertLessEqual(self.ck.SlotSizeSync.RETRY, 0.5)


class CyclePanesWithTabs(CyclePanes):
    """Two sessions as tabs in one pane: cycling steps between panes (the tab
    each shows), never onto the hidden tab of the pane you are already in."""

    def test_tabs_in_one_pane_count_once(self):
        self.write_state({"layout": "grid", "slots": ["a", "b", "c", "d"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        a, b, c, d = self.ck.leaves(st["tree"])
        panes = [{"id": "P1", "focused": False, "surface_ids": [f"S-{a}"], "selected_surface_id": f"S-{a}"},
                 {"id": "P2", "focused": True, "surface_ids": [f"S-{b}", f"S-{c}"], "selected_surface_id": f"S-{c}"},
                 {"id": "P3", "focused": False, "surface_ids": [f"S-{d}"], "selected_surface_id": f"S-{d}"}]
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: {"panes": panes} if m == "pane.list" else None
        self.ck.cmux_rpc = lambda m, p, timeout=5: True
        self.ck.focus_leaf = lambda h, t, leaf: None
        self.assertEqual(self.ck.cycle_panes("h", "t", 1), d)
        self.assertEqual(self.ck.cycle_panes("h", "t", -1), a)


class LinkDrops(Base):
    """A dropped link must show within seconds: ssh gives up on a silent
    master in ~6-9s, and every pane's tab says it is reconnecting the moment
    the host stream (one message every ~3s) goes quiet."""

    def test_ssh_notices_a_dead_link_within_ten_seconds(self):
        argv = self.ck.ssh_cmd("h")
        opts = dict(argv[i + 1].split("=", 1) for i, a in enumerate(argv) if a == "-o")
        self.assertLessEqual(int(opts["ServerAliveInterval"]) * int(opts["ServerAliveCountMax"]), 9)
        self.assertGreaterEqual(int(opts["ServerAliveCountMax"]), 2)  # one lost probe is not a drop

    def test_tabs_flag_a_stall_and_recover(self):
        w = self.ck.LinkWatch()
        names = {"S1": "alpha", "S2": ""}
        self.assertEqual(w.tick(True, names), {"S1": "alpha", "S2": "empty"})  # a restarted feeder clears leftovers
        self.assertIsNone(w.tick(True, names))                # healthy: leave titles to the panes
        down = w.tick(False, names)
        self.assertEqual(set(down), {"S1", "S2"})
        self.assertIn("reconnecting", down["S1"])
        self.assertIn("alpha", down["S1"])
        self.assertIsNone(w.tick(False, names))               # once per drop
        self.assertEqual(w.tick(True, names), {"S1": "alpha", "S2": "empty"})

    def test_the_stream_counts_as_stalled_after_a_few_missed_beats(self):
        self.assertLessEqual(self.ck.LINK_STALL, 10)
        self.assertGreater(self.ck.LINK_STALL, 6)             # the host sends every ~3s


class LinkFlapKeepsOrder(Base):
    """A link that drops and comes back within a second (Mac wake) must end
    with the session names: the titles are applied in order, not raced on
    background threads where 'reconnecting' could land last."""

    def test_titles_apply_in_order(self):
        calls = []
        self.ck.cmux = lambda *a, **k: calls.append(a) or None
        self.ck.cmux_bg = lambda *a: self.fail("titles must not go through background threads")
        self.ck.apply_titles({"S1": "x", "S2": "y"})
        self.assertEqual(calls, [("rename-tab", "--surface", "S1", "x"), ("rename-tab", "--surface", "S2", "y")])


class SlotReportsItsTTY(Base):
    """cmux uploads a pasted image to the host only for a surface whose TTY it
    knows (shell integration reports it; a slot runs no shell), else it pastes
    the Mac-local path, which Claude on the host can't read."""

    def test_slot_reports_tty_for_its_surface(self):
        calls = []
        self.ck.cmux_rpc = lambda m, p, timeout=5: calls.append((m, p)) or True
        os.environ["CMUX_WORKSPACE_ID"] = "WS-1"
        try:
            self.assertTrue(self.ck.report_slot_tty("SURF-1", "/dev/ttys010"))
        finally:
            del os.environ["CMUX_WORKSPACE_ID"]
        self.assertEqual(calls, [("surface.report_tty",
                                  {"workspace_id": "WS-1", "surface_id": "SURF-1", "tty_name": "ttys010"})])

    def test_no_report_without_ids(self):
        self.ck.cmux_rpc = lambda m, p, timeout=5: self.fail("nothing to report")
        os.environ.pop("CMUX_WORKSPACE_ID", None)
        self.assertFalse(self.ck.report_slot_tty("SURF-1", "/dev/ttys010"))
        os.environ["CMUX_WORKSPACE_ID"] = "WS-1"
        try:
            self.assertFalse(self.ck.report_slot_tty("", "/dev/ttys010"))
            self.assertFalse(self.ck.report_slot_tty("SURF-1", None))
        finally:
            del os.environ["CMUX_WORKSPACE_ID"]


class FeederReportsSlotTTYs(Base):
    """The feeder re-reports every live slot's TTY: a slot started before it
    reported its own, or one cmux forgot after a relaunch, still uploads."""

    def test_reports_each_live_slot_once(self):
        self.write_state({"layout": "cols", "slots": ["a", "b"]})
        st = self.ck.load_state("h", "t")
        self.surfaces(st)
        l1, l2 = self.ck.leaves(st["tree"])
        (self.rt / f"{l1}.loop").write_text("111")
        (self.rt / f"{l2}.loop").write_text("222")
        self.ck.pid_alive = lambda p: True
        self.ck.process_tty = lambda pid: {111: "ttys001", 222: "ttys002"}.get(pid)
        calls = []
        self.ck.cmux_rpc = lambda m, p, timeout=5: calls.append(p) or True
        seen = {}
        self.ck.report_slot_ttys("h", "t", seen)
        self.ck.report_slot_ttys("h", "t", seen)
        self.assertEqual(sorted((c["surface_id"], c["tty_name"], c["workspace_id"]) for c in calls),
                         [(f"S-{l1}", "ttys001", "WS"), (f"S-{l2}", "ttys002", "WS")])


class PaletteItems(Base):
    """Sessions and Docs go into cmux's command palette (palette.set_items);
    choosing one comes back as a feed action the feeder already handles."""

    TREE = {"children": {"rsi": {"children": {}, "sessions": [{"name": "rsi-project"}, {"name": "rsi-env"}]}},
            "sessions": [{"name": "sev2"}]}
    DOCS = [{"key": "ephy:a", "url": "https://ephy.amazon.dev/a/x", "title": "Notes", "system": "ephy",
             "project": "rsi-future", "tags": "rl env"},
            {"key": "bad", "url": "http://evil.example/x", "title": "Nope"}]

    def test_sessions_and_docs_become_palette_groups(self):
        groups = self.ck.palette_groups("dev02", self.TREE, self.DOCS)
        by_key = {g["key"]: g for g in groups}
        s = by_key[self.ck.FEED_KEY]
        self.assertEqual({i["title"] for i in s["items"]}, {"rsi-project", "rsi-env", "sev2"})
        self.assertIn("dev02", s["label"])
        rsi = next(i for i in s["items"] if i["title"] == "rsi-env")
        self.assertEqual(rsi["value"], "put:rsi-env")
        self.assertEqual(rsi["subtitle"], "rsi")
        d = by_key[self.ck.DOCS_FEED_KEY]
        self.assertEqual([i["value"] for i in d["items"]], ["openext:https://ephy.amazon.dev/a/x"])  # default browser; unsafe URL dropped
        self.assertIn("rl", d["items"][0]["keywords"])

    def test_sessions_own_the_switcher_and_docs_answer_to_d(self):
        groups = {g["key"]: g for g in self.ck.palette_groups("dev02", self.TREE, self.DOCS)}
        self.assertEqual((groups[self.ck.FEED_KEY]["prefix"], groups[self.ck.FEED_KEY]["default"]), ("t", True))
        self.assertEqual((groups[self.ck.DOCS_FEED_KEY]["prefix"], groups[self.ck.DOCS_FEED_KEY]["default"]), ("d", False))

    def test_a_palette_pick_on_the_docs_group_is_ours(self):
        ev = {"name": "sidebar.feed.action", "payload": {"key": self.ck.DOCS_FEED_KEY, "value": "opendoc:https://ephy.amazon.dev/a/x"}}
        self.assertEqual(self.ck.feed_action(ev), "opendoc:https://ephy.amazon.dev/a/x")

    def test_push_only_on_change_and_again_after_a_while(self):
        calls = []
        self.ck.cmux_rpc = lambda m, p, timeout=5: calls.append((m, p["key"])) or True
        pusher = self.ck.PalettePusher()
        groups = self.ck.palette_groups("dev02", self.TREE, self.DOCS)
        pusher.push(groups, now=0)
        self.assertEqual(len(calls), 2)
        pusher.push(groups, now=5)
        self.assertEqual(len(calls), 2)            # unchanged
        pusher.push(groups, now=5 + self.ck.PalettePusher.REFRESH)
        self.assertEqual(len(calls), 4)            # re-sent: cmux may have relaunched


class TreePopup(Base):
    """The tree pops up over the panes (sidebar.popup.show) and goes away once
    a pick lands."""

    def setUp(self):
        super().setUp()
        self.calls = []
        self.ck.cmux_rpc = lambda m, p, timeout=5: self.calls.append((m, p)) or True

    def test_popup_verb_shows_the_cockpit_sidebar(self):
        self.ck.tree_popup(True)
        self.assertEqual(self.calls, [("sidebar.popup.show", {"name": self.ck.SIDEBAR_NAME})])

    def test_a_pick_hides_the_popup_and_other_verbs_do_not(self):
        for verb in ("put", "putin", "opendoc", "openext", "drop", "splitwith"):
            self.ck.after_verb(verb)
        self.assertEqual([m for m, _ in self.calls], ["sidebar.popup.hide"] * 6)
        self.calls.clear()
        for verb in ("treeview", "doctab", "cycle", "zoom"):
            self.ck.after_verb(verb)
        self.assertEqual(self.calls, [])


class DocTapsOpenExternally(unittest.TestCase):
    """A tap on a doc row opens the default browser; a bmux tab is in the menu."""

    def test_sidebar_taps_send_openext(self):
        js = (Path(__file__).resolve().parent.parent / "sidebars" / "cockpit.js").read_text()
        self.assertEqual(js.count("send(`opendoc:"), 1)  # only "Open in a bmux tab"
        self.assertIn('Button("Open in a bmux tab", () => send(`opendoc:', js)


class UpIfNeededSeesEveryWindow(Base):
    """`up --if-needed` runs when any cmux window opens; list-workspaces only
    lists that window, so the cockpit in another window must not look gone
    and get rebuilt (a duplicate whose id then replaces the live one's)."""

    def args(self):
        import argparse
        return argparse.Namespace(host="h", tab="t", layout=None, rebuild=False, quiet=True,
                                  classic=False, native=False, if_needed=True)

    def run_up(self, tree):
        calls = []
        self.write_state({"layout": "single", "slots": ["a"]})
        self.ck.list_workspaces = lambda: []  # the new window has no cockpit workspace
        self.ck.panes_alive = lambda rt, st: True
        self.ck.native_supported = lambda: False
        self.ck.ensure_master = lambda host: True
        self.ck.cmux = lambda *a, **k: calls.append(a) or None
        rpc = self.ck.cmux_rpc_json
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: tree if m == "system.tree" else rpc(m, p, timeout)
        try:
            self.ck.cmd_up(self.args())
        except Exception:
            pass
        return calls

    def test_a_cockpit_in_another_window_is_left_alone(self):
        tree = {"windows": [{"id": "W1", "workspaces": [{"id": "WS", "title": "h \u00b7 t", "panes": []}]}]}
        calls = self.run_up(tree)
        self.assertFalse([c for c in calls if c and c[0] == "new-workspace"])
        self.assertEqual((self.rt / "workspace").read_text(), "WS")

    def test_a_closed_cockpit_is_rebuilt(self):
        calls = self.run_up({"windows": [{"id": "W1", "workspaces": []}]})
        self.assertTrue([c for c in calls if c and c[0] == "new-workspace"])

    def test_an_unreachable_cmux_does_not_rebuild(self):
        calls = self.run_up(None)
        self.assertFalse([c for c in calls if c and c[0] == "new-workspace"])


class AdoptsTheLiveWorkspace(Base):
    """A stale workspace id (a rebuild whose new workspace was closed) must not
    strand the feeder: it adopts the live workspace with the cockpit's title."""

    def tree(self, *spaces):
        return {"windows": [{"id": "W", "workspaces": [{"id": u, "title": t, "panes": []} for u, t in spaces]}]}

    def run_adopt(self, tree):
        self.ck.cmux_rpc_json = lambda m, p, timeout=5: tree if m == "system.tree" else None
        return self.ck.adopt_workspace("h", "t")

    def test_a_missing_id_is_replaced_by_the_live_cockpit(self):
        (self.rt / "workspace").write_text("GONE")
        self.assertTrue(self.run_adopt(self.tree(("LIVE", "h \u00b7 t"), ("X", "other"))))
        self.assertEqual((self.rt / "workspace").read_text(), "LIVE")
        # surface files from before the adoption still count, so closed panes get dropped
        self.assertLess((self.rt / "workspace").stat().st_mtime, time.time() - 3600)

    def test_a_live_id_is_kept(self):
        (self.rt / "workspace").write_text("WS")
        self.assertFalse(self.run_adopt(self.tree(("WS", "h \u00b7 t"), ("LIVE", "h \u00b7 t"))))
        self.assertEqual((self.rt / "workspace").read_text(), "WS")

    def test_nothing_is_adopted_when_cmux_is_unreachable_or_ambiguous(self):
        (self.rt / "workspace").write_text("GONE")
        self.assertFalse(self.run_adopt(None))
        self.assertFalse(self.run_adopt(self.tree(("A", "h \u00b7 t"), ("B", "h \u00b7 t"))))
        self.assertEqual((self.rt / "workspace").read_text(), "GONE")


class ConversationMode(Base):
    """convo:toggle shows the focused pane's session as the native
    conversation view, over a loopback forward to the bmux-mobile server."""

    def setUp(self):
        super().setUp()
        self.st = {"tree": self.ck.tsplit("horizontal", self.ck.pane_node(["A"]), self.ck.pane_node(["B"])),
                   "sessions": {"A": "alpha", "B": "beta"}, "active": "A"}
        self.write_state(self.st)
        self.surfaces(self.ck.load_state("h", "t"))
        self.ck.CONFIG_ROOT.mkdir(parents=True, exist_ok=True)
        (self.ck.CONFIG_ROOT / "conversation.json").write_text(
            json.dumps({"port": 8790, "origin": "https://tunnel.example"}))
        self.forwards = []
        self.forward_ok = True

        class Done:
            def __init__(self, rc):
                self.returncode = rc

        def run_ssh(argv, timeout, input=None, text=False, env=None):
            self.forwards.append(argv)
            return Done(0 if self.forward_ok else 1)
        self.ck.run_ssh = run_ssh
        self.shown = set()  # surfaces the fake app shows a conversation on
        base_rpc = self.ck.cmux_rpc_json

        def rpc_json(method, params, timeout=5):
            if method != "surface.conversation.set":
                return base_rpc(method, params, timeout)
            self.rpc.append((method, params))
            sid, state = params["surface_id"], params["state"]
            on = (sid not in self.shown) if state == "toggle" else state == "on"
            (self.shown.add if on else self.shown.discard)(sid)
            return {"surface_id": sid, "conversation": on}
        self.ck.cmux_rpc_json = rpc_json

    def convo_calls(self):
        return [p for m, p in self.rpc if m == "surface.conversation.set"]

    def test_toggle_on_forwards_loopback_and_targets_the_session(self):
        self.assertTrue(self.ck.toggle_conversation("h", "t", "A"))
        fwd = self.forwards[-1]
        self.assertIn("-O", fwd)
        self.assertEqual(fwd[fwd.index("-L") + 1], "127.0.0.1:8790:127.0.0.1:8790")
        self.assertEqual(self.convo_calls()[-1], {
            "surface_id": "S-A", "state": "toggle", "base_url": "http://127.0.0.1:8790",
            "origin": "https://tunnel.example", "session": "alpha"})

    def test_toggle_again_turns_it_off(self):
        self.ck.toggle_conversation("h", "t", "A")
        self.ck.toggle_conversation("h", "t", "A")
        self.assertEqual(self.shown, set())
        self.assertFalse(self.ck.conversation_mark("h", "t", "A"))

    def test_no_config_or_failed_forward_does_nothing(self):
        (self.ck.CONFIG_ROOT / "conversation.json").unlink()
        self.assertFalse(self.ck.toggle_conversation("h", "t", "A"))
        (self.ck.CONFIG_ROOT / "conversation.json").write_text(json.dumps({"port": 8790, "origin": "https://x"}))
        self.forward_ok = False
        self.assertFalse(self.ck.toggle_conversation("h", "t", "A"))
        self.assertEqual(self.convo_calls(), [])

    def test_a_bad_config_is_ignored(self):
        for cfg in ({"port": "8790", "origin": "https://x"}, {"port": 99999, "origin": "https://x"},
                    {"port": 8790, "origin": "javascript:x"}):
            (self.ck.CONFIG_ROOT / "conversation.json").write_text(json.dumps(cfg))
            self.assertIsNone(self.ck.conversation_config(), cfg)

    def test_a_new_session_in_the_pane_is_retargeted(self):
        self.ck.toggle_conversation("h", "t", "A")
        self.ck.assign("h", "t", "A", "gamma")
        self.assertEqual(self.convo_calls()[-1]["session"], "gamma")
        self.assertEqual(self.convo_calls()[-1]["state"], "on")

    def test_a_pane_with_a_new_surface_starts_in_terminal_mode(self):
        self.ck.toggle_conversation("h", "t", "A")
        (self.rt / "A.surface").write_text("S-A2")  # rebuilt pane: the overlay died with the old surface
        self.ck.assign("h", "t", "A", "gamma")
        self.assertEqual(len(self.convo_calls()), 1)
        self.ck.toggle_conversation("h", "t", "A")
        self.assertEqual(self.shown, {"S-A", "S-A2"})

    def test_all_turns_every_pane_on_then_off(self):
        self.assertTrue(self.ck.toggle_all_conversations("h", "t"))
        on = {p["surface_id"]: p for p in self.convo_calls()}
        self.assertEqual(set(on), {"S-A", "S-B"})
        self.assertEqual({p["session"] for p in on.values()}, {"alpha", "beta"})
        self.assertTrue(self.ck.any_conversation("h", "t"))
        self.ck.toggle_all_conversations("h", "t")
        self.assertEqual([p["state"] for p in self.convo_calls()[-2:]], ["off", "off"])
        self.assertFalse(self.ck.any_conversation("h", "t"))

    def test_all_with_one_pane_in_terminal_mode_turns_the_rest_on(self):
        self.ck.toggle_conversation("h", "t", "A")
        self.ck.toggle_all_conversations("h", "t")
        self.assertEqual(self.convo_calls()[-1], dict(self.convo_calls()[-1], surface_id="S-B", state="on"))
        self.assertTrue(self.ck.conversation_mark("h", "t", "A"))

    def test_all_skips_empty_panes(self):
        st = self.ck.load_state("h", "t")
        st["sessions"]["B"] = ""
        self.ck.save_state("h", "t", st)
        self.ck.toggle_all_conversations("h", "t")
        self.assertEqual([p["surface_id"] for p in self.convo_calls()], ["S-A"])

    def test_closing_the_view_in_the_app_does_not_cost_a_click(self):
        self.ck.toggle_conversation("h", "t", "A")
        self.shown.discard("S-A")  # the view's own Terminal button
        self.ck.toggle_conversation("h", "t", "A")
        self.assertEqual(self.shown, {"S-A"})
        self.assertTrue(self.ck.conversation_mark("h", "t", "A"))

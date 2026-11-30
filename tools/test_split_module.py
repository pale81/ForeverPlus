"""Tests for `split_module.py audit`: python3 tools/test_split_module.py."""
import importlib.util
import os
import tempfile
import textwrap
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("split_module", os.path.join(HERE, "split_module.py"))
split_module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(split_module)

HEAD = """\
local _, ns = ...
local P = {} -- shared with the Foo*.lua files after this one in ForeverPlus.toc
ns.FooPrivate = P
"""


def lua(text):
    return textwrap.dedent(text).replace("    ", "\t")


class Audit(unittest.TestCase):
    def run_audit(self, first, second):
        with tempfile.TemporaryDirectory() as root:
            os.mkdir(os.path.join(root, "Modules"))
            with open(os.path.join(root, "ForeverPlus.toc"), "w") as f:
                f.write("## Title: Test\nModules\\Foo.lua\nModules\\FooBar.lua\n")
            with open(os.path.join(root, "Modules", "Foo.lua"), "w") as f:
                f.write(HEAD + lua(first))
            with open(os.path.join(root, "Modules", "FooBar.lua"), "w") as f:
                f.write("local _, ns = ...\nlocal P = ns.FooPrivate\n" + lua(second))
            return split_module.audit_findings(root)

    def test_clean_split(self):
        found = self.run_audit("""
            local LIMIT = 3
            local function Count(t) return #t end
            P.LIMIT = LIMIT
            P.Count = Count
        """, """
            local Count, LIMIT = P.Count, P.LIMIT
            print(Count({}) < LIMIT)
        """)
        self.assertEqual(found, [])

    def test_imported_name_set_again_is_found(self):
        found = self.run_audit("""
            local total = 0
            local function Add(n)
                total = total + n
            end
            P.Add = Add
            P.total = total
        """, """
            local Add, total = P.Add, P.total
            Add(1)
            print(total)
        """)
        self.assertEqual(len(found), 1)
        self.assertIn("total", found[0])
        self.assertIn("Foo.lua:7", found[0])

    def test_table_fields_and_function_locals_are_not_found(self):
        found = self.run_audit("""
            local total = 0
            local defaults = {
                total = 1,
                other = { total = 2 },
                total = 3
            }
            local function Reset()
                local total = 5
                total = 6
                return total
            end
            local function Walk(total)
                total = total + 1
                return total
            end
            P.total = total
            P.Reset, P.Walk, P.defaults = Reset, Walk, defaults
        """, """
            local total = P.total
            print(total)
        """)
        self.assertEqual(found, [])

    def test_forward_declared_function_defined_at_load_is_not_found(self):
        found = self.run_audit("""
            local Show
            local function Queue() Show() end
            function Show() end
            P.Queue = Queue
            P.Show = Show
        """, """
            local Show = P.Show
            Show()
        """)
        self.assertEqual(found, [])

    def test_moved_state_used_without_p_is_found(self):
        found = self.run_audit("""
            P.busy = false
            local function Start() P.busy = true end
            P.Start = Start
        """, """
            local Start = P.Start
            Start()
            print(busy)
        """)
        self.assertEqual(len(found), 1)
        self.assertIn("busy", found[0])

    def test_local_of_an_earlier_part_used_as_global_is_found(self):
        found = self.run_audit("""
            local function Clamp(v) return v end
            P.Ready = true
        """, """
            print(Clamp(2), P.Ready)
        """)
        self.assertEqual(len(found), 1)
        self.assertIn("Clamp", found[0])


if __name__ == "__main__":
    unittest.main()

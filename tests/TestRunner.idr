||| The single test executable for the whole suite.
|||
||| Building one executable avoids the per-test link failures this rc2
||| backend produces when several executables reuse the same TTC tree.
module TestRunner

import AnimationTest
import BeamTest
import CatalogTest
import ChaseTest
import WakeTest
import DiagAttackTest
import RunTest
import RuntoTest
import DragonBreathTest
import CombatTest
import CoreTest
import DrainTest
import DungeonTest
import FlyingTest
import SleepTest
import ConfuseTest
import ErraticTest
import FuzzTest
import HoldScrollTest
import M3Test
import M4Test
import M5Test
import MapViewTest
import MouseTest
import PerfTest
import PersistTest
import PolymorphTest
import PotionTest
import PlaybackTest
import ReplayTest
import GoldenReplayTest
import ScareScrollTest
import SettingsTest
import RngTest
import StartupTest
import SubsTest
import ThemeTest
import TrapMessageTest
import ViewTest
import ViewItemTest

%default covering

main : IO ()
main = do
  RngTest.run
  CoreTest.run
  BeamTest.run
  DungeonTest.run
  AnimationTest.run
  CatalogTest.run
  CombatTest.run
  FuzzTest.run
  HoldScrollTest.run
  DrainTest.run
  FlyingTest.run
  SleepTest.run
  ConfuseTest.run
  ErraticTest.run
  ChaseTest.run
  WakeTest.run
  DiagAttackTest.run
  RuntoTest.run
  RunTest.run
  DragonBreathTest.run
  M3Test.run
  M4Test.run
  M5Test.run
  PolymorphTest.run
  PotionTest.run
  MapViewTest.run
  MouseTest.run
  ReplayTest.run
  GoldenReplayTest.run
  ScareScrollTest.run
  SettingsTest.run
  PersistTest.run
  SubsTest.run
  ViewTest.run
  ViewItemTest.run
  ThemeTest.run
  TrapMessageTest.run
  StartupTest.run
  PerfTest.run
  PlaybackTest.run
  putStrLn "all tests passed"

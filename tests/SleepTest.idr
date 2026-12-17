||| Sleep-scroll duration.
|||
||| The original `S_SLEEP` adds `rnd(SLEEPTIME) + 4` to `no_command`,
||| where `SLEEPTIME` is `spread(5)` and evaluates to 5.  The reader
||| therefore loses 4..8 actions.  Kept in its own small module so the
||| large M4 test does not grow past the memory budget of the rc2 type
||| checker.
module SleepTest

import Data.List
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Types
import System

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

withoutMonsters : Game -> Game
withoutMonsters g =
  let lvl : Level
      lvl = { monsters := [] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

scroll : ItemId -> ScrollKind -> Item
scroll iid k = MkItem iid (Scroll k) InPack 1 0 False 0 False 0

addToPack : List Item -> Game -> Game
addToPack items g =
  let p : Player
      p = { inventory := map (.id) items ++ g.player.inventory } g.player
  in { items := g.items ++ items, player := p } g

sleepAfterReading : Bits64 -> Outcome
sleepAfterReading seed =
  step (Read 500)
    ({ rng := fromSeed seed }
       (addToPack [scroll 500 ScrollSleep] (withoutMonsters sampleGame)))

durationAfterReading : Bits64 -> Int32
durationAfterReading seed =
  statusTurns Sleeping (sleepAfterReading seed).game.player

public export
run : IO ()
run = do
  let out = sleepAfterReading 12345
  check "the sleep scroll consumes the generator"
    (stateHex out.game.rng /= stateHex (fromSeed 12345))

  let (extra, _) = uniform 5 (fromSeed 12345)
      expected = cast extra + 4
  check "the sleep scroll duration is rnd(5)+4 actions"
    (durationAfterReading 12345 == expected)

  let seeds = the (List Bits64) [1 .. 100]
      durations = map durationAfterReading seeds
  check "the sleep scroll lasts four to eight actions"
    (all (\d => d >= 4 && d <= 8) durations)
  check "the sleep scroll can reach both ends"
    (elem 4 durations && elem 8 durations)

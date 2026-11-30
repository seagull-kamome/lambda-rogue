||| Trap message tests.
|||
||| The original `be_trapped` prints one sentence per trap instead of a
||| generic "You trigger a ..." line.  Arrow and dart traps also use their
||| own kill sentences and do not print a separate damage line.
module TrapMessageTest

import Data.List
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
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

contains : String -> String -> Bool
contains needle hay = isInfixOf (unpack needle) (unpack hay)

hasMessage : String -> Outcome -> Bool
hasMessage text out = any (\m => m.text == text) out.messages

hasMessageContaining : String -> Outcome -> Bool
hasMessageContaining text out = any (\m => contains text m.text) out.messages

setPlayer : Coord -> Game -> Game
setPlayer c g =
  let p : Player
      p = { pos := c } g.player
  in { player := p } g

setHp : Int32 -> Game -> Game
setHp hp g =
  let p : Player
      p = { hp := hp } g.player
  in { player := p } g

setTraps : List Trap -> Game -> Game
setTraps ts g =
  let lvl : Level
      lvl = { traps := ts } (currentLevel g)
  in updateCurrentLevel (const lvl) g

withoutMonsters : Game -> Game
withoutMonsters g =
  let lvl : Level
      lvl = { monsters := [] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

base : Game
base = setPlayer (MkCoord 4 5) (withoutMonsters sampleGame)

trapped : Bits64 -> TrapKind -> Game -> Game
trapped seed kind g =
  { rng := fromSeed seed } (setTraps [MkTrap (MkCoord 5 5) kind False] g)

arrowHitSeed, arrowMissSeed, dartHitSeed, dartMissSeed : Bits64
arrowHitSeed = 0
arrowMissSeed = 1
dartHitSeed = 0
dartMissSeed = 1

public export
run : IO ()
run = do
  let outArrow = step (Move E) (trapped arrowHitSeed ArrowTrap base)
  check "an arrow hit prints only the original sentence"
    (hasMessage "oh no! An arrow shot you" outArrow
     && not (hasMessageContaining "You take" outArrow)
     && not (hasMessageContaining "You trigger" outArrow))

  let outArrowMiss = step (Move E) (trapped arrowMissSeed ArrowTrap base)
  check "an arrow miss keeps the original sentence"
    (hasMessage "an arrow shoots past you" outArrowMiss
     && not (hasMessageContaining "You trigger" outArrowMiss))

  let outArrowDeath = step (Move E)
                        (setHp 1 (trapped arrowHitSeed ArrowTrap base))
  check "an arrow kill uses the original sentence"
    (hasMessage "An arrow killed you" outArrowDeath
     && outArrowDeath.game.over == Just (Dead (KilledByTrap ArrowTrap))
     && not (hasMessageContaining "You take" outArrowDeath))

  let outDart = step (Move E) (trapped dartHitSeed DartTrap base)
  check "a dart hit prints only the original sentence"
    (hasMessage "a small dart just hit you in the shoulder" outDart
     && not (hasMessageContaining "You take" outDart)
     && not (hasMessageContaining "You trigger" outDart))

  let outDartDeath = step (Move E)
                       (setHp 1 (trapped dartHitSeed DartTrap base))
  check "a dart kill uses the original sentence"
    (hasMessage "A poisoned dart killed you" outDartDeath
     && outDartDeath.game.over == Just (Dead (KilledByTrap DartTrap))
     && not (hasMessageContaining "You take" outDartDeath))

  let outBear = step (Move E)
                  (trapped 0 Bear base)
  check "a bear trap uses the original sentence"
    (hasMessage "You are caught in a bear trap" outBear
     && not (hasMessageContaining "You trigger" outBear))

  let outSleep = step (Move E)
                   (trapped 0 Sleep base)
  check "sleeping gas uses the original sentence"
    (hasMessage "A strange white mist envelops you and you fall asleep"
       outSleep
     && not (hasMessage "You fall asleep." outSleep))

  let outRust = step (Move E)
                  (trapped 0 Rust base)
  check "a rust trap starts with the original water sentence"
    (hasMessage "A gush of water hits you on the head" outRust)

  let outPit = step (Move E)
                 (trapped 0 TrapDoor base)
  check "a trapdoor uses the original sentence"
    (hasMessage "You fell into a trap!" outPit
     && not (hasMessageContaining "You trigger" outPit))

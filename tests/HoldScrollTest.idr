||| Hold-monster scroll tests.
|||
||| The original `S_HOLD` only freezes monsters that are already running
||| at the player (`ISRUN`) and within the 5x5 square around the hero.
||| It identifies the scroll only when at least one monster is held.
module HoldScrollTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Types
import System

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

hasMessage : String -> Outcome -> Bool
hasMessage text out = any (\m => m.text == text) out.messages

scroll : ItemId -> Item
scroll iid =
  MkItem iid (Scroll ScrollHoldMonster) InPack 1 0 False 0 False 0

addToPack : List Item -> Game -> Game
addToPack items g =
  let p : Player
      p = { inventory := map (.id) items ++ g.player.inventory } g.player
  in { items := g.items ++ items, player := p } g

setMonsters : List Monster -> Game -> Game
setMonsters ms g =
  let lvl0 = currentLevel g
      lvl : Level
      lvl = { monsters := ms } lvl0
  in updateCurrentLevel (const lvl) g

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

held : Monster -> Bool
held m = any (\s => s.statusKind == Held) m.statuses

base : Game
base =
  let lvl0 = currentLevel sampleGame
      lvl : Level
      lvl = { monsters := [] } lvl0
  in updateCurrentLevel (const lvl) sampleGame

export
run : IO ()
run = do
  let chaser = MkMonster 1 Emu (MkCoord 5 5) 4 4 Chasing []
      sleeper = MkMonster 2 Emu (MkCoord 3 5) 4 4 Asleep []
      far = MkMonster 3 Emu (MkCoord 7 5) 4 4 Chasing []
      out = step (Read 800)
              (addToPack [scroll 800]
                (setMonsters [chaser, sleeper, far] base))
  check "hold monster freezes a chasing monster in range"
    (maybe False held (monsterById 1 out.game))
  check "hold monster uses the singular message and identifies itself"
    (hasMessage "The monster freezes." out
     && elem (Scroll ScrollHoldMonster) out.game.knownKinds)
  check "hold monster leaves sleeping and distant monsters free"
    (maybe False (not . held) (monsterById 2 out.game)
     && maybe False (not . held) (monsterById 3 out.game))

  let onlyFar = step (Read 801)
                  (addToPack [scroll 801]
                    (setMonsters [far] base))
  check "hold monster with no running target stays unidentified"
    (hasMessage "You feel a strange sense of loss." onlyFar
     && not (elem (Scroll ScrollHoldMonster) onlyFar.game.knownKinds))

  let preHeld = MkMonster 5 Emu (MkCoord 5 5) 4 4 Chasing
                  [MkStatus Held 1]
      reheld = step (Read 803)
                 (addToPack [scroll 803]
                   (setMonsters [preHeld] base))
  check "hold monster ignores an already held monster"
    (hasMessage "You feel a strange sense of loss." reheld)

  let other = MkMonster 4 Emu (MkCoord 3 5) 4 4 Chasing []
      both = step (Read 802)
               (addToPack [scroll 802]
                 (setMonsters [chaser, other] base))
  check "hold monster uses the plural message for several monsters"
    (hasMessage "The monsters around you freeze." both)

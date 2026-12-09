||| Bolt reflection tests.
|||
||| The original `fire_bolt` bounces off walls.  These checks pin down the
||| wall-face inference, the stop at the player's own square, and the rule
||| that a closed door stops a bolt instead of reflecting it.
module BeamTest

import Data.List
import Data.Maybe
import Data.Vect
import LambdaRogue.Core.Combat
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

wand : ItemId -> WandKind -> Int32 -> Item
wand iid k charges = MkItem iid (Wand k) InPack 1 0 False charges False

addToPack : List Item -> Game -> Game
addToPack items g =
  let p : Player
      p = { inventory := map (.id) items ++ g.player.inventory } g.player
  in { items := g.items ++ items, player := p } g

withoutMonsters : Game -> Game
withoutMonsters g =
  let lvl : Level
      lvl = { monsters := [] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

setMonster : Monster -> Game -> Game
setMonster m g =
  let lvl : Level
      lvl = { monsters := [m] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

||| Find the first seed whose magic saving throw fails for the kind.
failedMagicSaveSeed : MonsterKind -> Bits64 -> Bits64
failedMagicSaveSeed k s =
  let probe = MkMonster 1 k (MkCoord 6 5) 100 100 Awake []
  in if fst (monsterMagicSave probe (fromSeed s))
        then failedMagicSaveSeed k (s + 1)
        else s

base : Game
base = withoutMonsters sampleGame

public export
run : IO ()
run = do
  -- The player stands at (4,5).  A north-east bolt leaves the room at
  -- (7,2), where the north wall flips only its vertical component, so it
  -- continues south-east through (8,3) and (9,4).  Neither (8,3) nor
  -- (9,4) lies on the straight north-east line.
  let offLine = MkMonster 1 Emu (MkCoord 9 4) 100 100 Awake []
      gBounce = { rng := fromSeed (failedMagicSaveSeed Emu 0) }
                  (setMonster offLine
                    (addToPack [wand 800 WandLightning 5] base))
      outBounce = step (Zap 800 NE) gBounce
  check "a bolt bounces off a wall onto a new line"
    (case monsterById 1 outBounce.game of
       Just m => m.hp < 100
       Nothing => False)

  -- A west bolt hits the wall at (1,5), returns east, and stops on the
  -- player's square.  The monster east of the player is never on the
  -- outbound line, so it must stay unharmed.
  let behind = MkMonster 2 Emu (MkCoord 5 5) 100 100 Awake []
      gStop = { rng := fromSeed (failedMagicSaveSeed Emu 0) }
                (setMonster behind
                  (addToPack [wand 801 WandLightning 5] base))
      outStop = step (Zap 801 W) gStop
  check "a reflected bolt stops at the player"
    (maybe False (\m => m.hp == 100) (monsterById 2 outStop.game))

  -- Put a closed door at (6,5).  The bolt stops in front of it instead
  -- of continuing to the monster behind it or reflecting back west.
  let tiles = setTile (MkCoord 6 5) (Door Closed) (currentLevel base).tiles
      shielded = MkMonster 3 Emu (MkCoord 7 5) 100 100 Awake []
      gDoor = { rng := fromSeed (failedMagicSaveSeed Emu 0) }
                (setMonster shielded
                  (addToPack [wand 802 WandLightning 5] base))
      gDoor' = updateCurrentLevel (\l => { tiles := tiles } l) gDoor
      outDoor = step (Zap 802 E) gDoor'
  check "a closed door stops a bolt instead of reflecting it"
    (maybe False (\m => m.hp == 100) (monsterById 3 outDoor.game))

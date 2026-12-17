||| Passage targeting for the wand of drain life.
|||
||| Kept in its own small module so the large M4 test does not grow past
||| the memory budget of the rc2 type checker.
module DrainTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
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
wand iid k charges = MkItem iid (Wand k) InPack 1 0 False charges False 0

setMonsters : List Monster -> Game -> Game
setMonsters ms g =
  let lvl : Level
      lvl = { monsters := ms } (currentLevel g)
  in updateCurrentLevel (const lvl) g

setPlayer : (Player -> Player) -> Game -> Game
setPlayer f g =
  let p : Player
      p = f g.player
  in { player := p } g

setPreviousRoom : Maybe Room -> Game -> Game
setPreviousRoom r g = { previousRoom := r } g

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

addToPack : List Item -> Game -> Game
addToPack items g =
  let p : Player
      p = { inventory := map (.id) items ++ g.player.inventory } g.player
  in { items := g.items ++ items, player := p } g

public export
run : IO ()
run = do
  let base = sampleGame
      targets =
        [ MkMonster 1 Emu (MkCoord 27 5) 100 100 Awake []
        , MkMonster 2 Orc (MkCoord 29 5) 100 100 Awake []
        , MkMonster 3 Kestrel (MkCoord 36 5) 100 100 Awake []
        ]
      g = setPlayer (\p => { hp := 10, pos := MkCoord 25 5 } p)
            (addToPack [wand 414 WandDrainLife 5]
              (setMonsters targets base))
      out = step (Zap 414 E) g
  check "drain life reaches the whole corridor"
    (maybe False (\m => m.hp == 98) (monsterById 1 out.game)
     && maybe False (\m => m.hp == 98) (monsterById 2 out.game))
  check "drain life skips a monster in a room off the corridor"
    (maybe False (\m => m.hp == 100) (monsterById 3 out.game))

  let doorBase = setPlayer (\p => { hp := 10, pos := MkCoord 22 5 } p)
                   (addToPack [wand 415 WandDrainLife 5]
                     (setMonsters
                       [ MkMonster 1 Emu (MkCoord 18 5) 100 100 Awake []
                       , MkMonster 2 Orc (MkCoord 25 5) 100 100 Awake []
                       , MkMonster 3 Kestrel (MkCoord 36 5) 100 100 Awake []
                       ] base))
      outDoor = step (Zap 415 E)
                  (setPreviousRoom (Just (MkRoom 2 2 20 8 False)) doorBase)
  check "drain life on a door also reaches the room just left"
    (maybe False (\m => m.hp == 98) (monsterById 1 outDoor.game))
  check "drain life on a door still drains the passage"
    (maybe False (\m => m.hp == 98) (monsterById 2 outDoor.game))
  check "drain life on a door skips the far room"
    (maybe False (\m => m.hp == 100) (monsterById 3 outDoor.game))

||| Flying-monster movement.
|||
||| The original `runners` gives an `ISFLY` monster another whole
||| `move_monst` only while `dist_cp` (squared Euclidean distance) is at
||| least 3 after its first move.  That is the same as "still not
||| adjacent".  Kept in its own small module so the large M4 test does not
||| grow past the memory budget of the rc2 type checker.
module FlyingTest

import Data.List
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Types
import System

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

setMonster : Monster -> Game -> Game
setMonster m g =
  let lvl : Level
      lvl = { monsters := [m] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

setPlayer : (Player -> Player) -> Game -> Game
setPlayer f g =
  let p : Player
      p = f g.player
  in { player := p } g

monsterById : MonsterId -> Game -> Maybe Monster
monsterById i g = find (\m => m.id == i) (currentLevel g).monsters

attacksBy : MonsterId -> Outcome -> Nat
attacksBy i out =
  length (filter (\e => case e of
                          MonsterAttacked j _ => j == i
                          _ => False)
                 out.events)

at : MonsterKind -> Coord -> List Status -> Monster
at kind c ss = MkMonster 1 kind c 100 100 Chasing ss

public export
run : IO ()
run = do
  let base = sampleGame

  let farFlyer = step Wait (setMonster (at Kestrel (MkCoord 8 5) []) base)
  check "a flying monster moves twice while far"
    (maybe False (\m => m.pos == MkCoord 6 5) (monsterById 1 farFlyer.game))

  let farWalker = step Wait (setMonster (at Emu (MkCoord 8 5) []) base)
  check "a non-flying monster moves once while far"
    (maybe False (\m => m.pos == MkCoord 7 5) (monsterById 1 farWalker.game))

  let threeFlyer = step Wait (setMonster (at Kestrel (MkCoord 7 5) []) base)
  check "a flying monster at distance three moves twice and stops adjacent"
    (maybe False (\m => m.pos == MkCoord 5 5) (monsterById 1 threeFlyer.game)
     && attacksBy 1 threeFlyer == 0)

  let twoFlyer = step Wait (setMonster (at Kestrel (MkCoord 6 5) []) base)
  check "a flying monster at distance two moves once and does not attack"
    (maybe False (\m => m.pos == MkCoord 5 5) (monsterById 1 twoFlyer.game)
     && attacksBy 1 twoFlyer == 0)

  let hastedFlyer =
        step Wait (setMonster (at Kestrel (MkCoord 10 5)
                                        [MkStatus Hasted 10]) base)
  check "a hasted flying monster uses both extra moves"
    (maybe False (\m => m.pos == MkCoord 6 5) (monsterById 1 hastedFlyer.game))

  let adjacentFlyer =
        step Wait (setPlayer (\p => { hp := 1000, maxHp := 1000, armor := 100 } p)
                     (setMonster (at Kestrel (MkCoord 5 5) []) base))
  check "an adjacent flying monster attacks once"
    (attacksBy 1 adjacentFlyer == 1)

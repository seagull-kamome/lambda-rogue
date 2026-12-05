||| Diagonal melee reach.
|||
||| The original `chase()` only treats the hero's cell as reachable when
||| it passes `diag_ok`: a diagonal attack needs both orthogonal cells to
||| be passable terrain.  A monster blocked by a wall corner must step to
||| an orthogonal cell instead of striking through it.
module DiagAttackTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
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

setPlayer : Coord -> Game -> Game
setPlayer c g =
  let p : Player
      p = { pos := c } g.player
  in { player := p } g

setArmor : Int32 -> Game -> Game
setArmor a g =
  let p : Player
      p = { armor := a } g.player
  in { player := p } g

setMonster : Monster -> Game -> Game
setMonster m g =
  let lvl : Level
      lvl = { monsters := [m] } (currentLevel g)
  in updateCurrentLevel (const lvl) g

setTileAt : Coord -> Tile -> Game -> Game
setTileAt c t g =
  let lvl0 = currentLevel g
      lvl : Level
      lvl = { tiles := setTile c t lvl0.tiles } lvl0
  in updateCurrentLevel (const lvl) g

monsterOf : Game -> Maybe Monster
monsterOf g = head' (currentLevel g).monsters

||| A player with AC 100 is always hit, so a missing attack is visible in
||| the HP total as well as in the event list.
gameWith : MonsterKind -> Coord -> Game
gameWith k c =
  setMonster (MkMonster 1 k c 100 100 Chasing [])
    (setArmor 100 (setPlayer (MkCoord 5 5) (withoutMonsters sampleGame)))

attacked : Outcome -> Bool
attacked out = any (\e => case e of
                            MonsterAttacked _ _ => True
                            _ => False)
                   out.events

keptHp : Game -> Outcome -> Bool
keptHp before out = out.game.player.hp == before.player.hp

at : Coord -> Outcome -> Bool
at c out = maybe False (\m => m.pos == c) (monsterOf out.game)

public export
run : IO ()
run = do
  let orthogonal = gameWith Kestrel (MkCoord 6 5)
      outOrthogonal = step Wait orthogonal
  check "an orthogonal monster attacks"
    (attacked outOrthogonal
     && outOrthogonal.game.player.hp < orthogonal.player.hp)

  let openDiag = gameWith Kestrel (MkCoord 6 6)
      outOpen = step Wait openDiag
  check "an open diagonal monster attacks"
    (attacked outOpen && outOpen.game.player.hp < openDiag.player.hp)

  let wall = setTileAt (MkCoord 6 5) Rock (gameWith Kestrel (MkCoord 6 6))
      outWall = step Wait wall
  check "a wall beside a diagonal blocks the attack"
    (not (attacked outWall) && keptHp wall outWall)
  check "the blocked diagonal monster steps to an orthogonal cell"
    (at (MkCoord 5 6) outWall)

  let corner = setTileAt (MkCoord 5 6) Rock
                 (setTileAt (MkCoord 6 5) Rock (gameWith Kestrel (MkCoord 6 6)))
      outCorner = step Wait corner
  check "two walls keep a diagonal monster from attacking or moving"
    (not (attacked outCorner) && keptHp corner outCorner
     && at (MkCoord 6 6) outCorner)

  let door = setTileAt (MkCoord 6 5) (Door Closed) (gameWith Kestrel (MkCoord 6 6))
      outDoor = step Wait door
  check "a closed door counts as passable for a diagonal attack"
    (attacked outDoor && outDoor.game.player.hp < door.player.hp)

  let greedyOpen = gameWith Orc (MkCoord 6 6)
      outGreedyOpen = step Wait greedyOpen
  check "a greedy monster attacks on an open diagonal"
    (attacked outGreedyOpen
     && outGreedyOpen.game.player.hp < greedyOpen.player.hp)

  let greedyWall = setTileAt (MkCoord 6 5) Rock (gameWith Orc (MkCoord 6 6))
      outGreedyWall = step Wait greedyWall
  check "a greedy monster does not attack a blocked diagonal"
    (not (attacked outGreedyWall) && keptHp greedyWall outGreedyWall)
  check "a blocked greedy diagonal still steps closer"
    (at (MkCoord 5 6) outGreedyWall)

  let flyOpen = gameWith VenusFlytrap (MkCoord 6 6)
      outFlyOpen = step Wait flyOpen
  check "a venus flytrap attacks an open diagonal"
    (attacked outFlyOpen && outFlyOpen.game.player.hp < flyOpen.player.hp)

  let flyWall = setTileAt (MkCoord 6 5) Rock (gameWith VenusFlytrap (MkCoord 6 6))
      outFlyWall = step Wait flyWall
  check "a venus flytrap cannot attack a blocked diagonal"
    (not (attacked outFlyWall) && keptHp flyWall outFlyWall
     && at (MkCoord 6 6) outFlyWall)

  putStrLn "diagonal attack tests passed"

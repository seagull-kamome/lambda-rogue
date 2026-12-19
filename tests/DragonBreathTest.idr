||| Dragon fire breath visibility.
|||
||| Rogue 5.4.4 only lets a dragon breathe fire when the player can see
||| it.  Blindness suppresses the attack before the one-in-five roll, so
||| the dragon approaches without consuming the breath roll.  Concealed
||| monsters are also excluded, matching the shared visibility boundary.
module DragonBreathTest

import Data.List
import Data.Maybe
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

hasMessageContaining : String -> Outcome -> Bool
hasMessageContaining text out = any (\m => contains text m.text) out.messages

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

withStatus : StatusKind -> Int32 -> Game -> Game
withStatus k turns g =
  let p : Player
      p = { statuses := MkStatus k turns :: g.player.statuses } g.player
  in { player := p } g

vulnerablePlayer : Game -> Game
vulnerablePlayer g =
  let p : Player
      p = { armor := 100, hp := 100, maxHp := 100 } g.player
  in { player := p } g

dragonGame : Game
dragonGame =
  vulnerablePlayer
    (setMonster (MkMonster 21 Dragon (MkCoord 10 5) 50 50 Chasing [])
      (withoutMonsters sampleGame))

seedList : List Bits64
seedList =
  [ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
  , 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31 ]

stepSeed : Bits64 -> Game -> Outcome
stepSeed k g = step Wait ({ rng := fromSeed k } g)

visibleOutcomes : List Outcome
visibleOutcomes = map (\k => stepSeed k dragonGame) seedList

blindGame : Game
blindGame = withStatus Blinded 20 dragonGame

blindOutcomes : List Outcome
blindOutcomes = map (\k => stepSeed k blindGame) seedList

dragonPos : Outcome -> Maybe Coord
dragonPos out =
  map (.pos) (find (\m => m.id == 21) (currentLevel out.game).monsters)

public export
run : IO ()
run = do
  check "a visible dragon sometimes breathes fire at range"
    (any (hasMessageContaining "breathes fire") visibleOutcomes)

  check "a blinded player is never breathed on by a dragon"
    (not (any (hasMessageContaining "breathes fire") blindOutcomes))

  check "a blinded player takes no damage from a dragon at range"
    (all (\o => o.game.player.hp == 100) blindOutcomes)

  check "blindness suppresses the fire breath roll"
    (all (\(k, o) => o.game.rng == fromSeed k) (zip seedList blindOutcomes))

  check "a blinded dragon still approaches the player"
    (all (\o => dragonPos o == Just (MkCoord 9 5)) blindOutcomes)

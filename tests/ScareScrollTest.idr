||| Scare-monster scroll pickup tests.
|||
||| The original marks every item that enters the pack with `ISFOUND`.
||| A scare-monster scroll that has been picked up before turns to dust
||| when it is picked up again.  These checks live in their own module to
||| keep the already large M4Test from growing further.
module ScareScrollTest

import Data.List
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Replay
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Types
import LambdaRogue.Persist.Save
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

scroll : ItemId -> ScrollKind -> Item
scroll iid k =
  MkItem iid (Scroll k) (OnFloor 1 (MkCoord 4 5)) 1 0 False 0 False 0

withScroll : Item -> Game -> Game
withScroll it g =
  let (apps, _) = rollAppearances (fromSeed 1)
  in { items := [it], foundItems := [], nextItemId := it.id + 1,
       appearances := apps,
       player := { inventory := [] } g.player } g

inPack : ItemId -> Game -> Bool
inPack iid g = elem iid g.player.inventory

onFloor : ItemId -> Game -> Bool
onFloor iid g = any (\i => i.id == iid
                           && i.location == OnFloor 1 (MkCoord 4 5)) g.items

export
run : IO ()
run = do
  let g0 = withScroll (scroll 700 ScrollScareMonster) sampleGame
      out1 = step PickUp g0
  check "a fresh scare scroll is picked up normally"
    (inPack 700 out1.game && not (onFloor 700 out1.game))
  check "picking up an item records it as found"
    (elem 700 out1.game.foundItems)

  let outDrop = step (Drop 700) out1.game
      out2 = step PickUp outDrop.game
  check "a dropped scare scroll turns to dust on the second pickup"
    (not (inPack 700 out2.game)
     && not (onFloor 700 out2.game)
     && hasMessageContaining "turns to dust" out2)
  check "the destroyed scroll stays in the found list"
    (elem 700 out2.game.foundItems)

  let gOther = withScroll (scroll 701 ScrollMagicMapping) sampleGame
      other1 = step PickUp gOther
      otherDrop = step (Drop 701) other1.game
      other2 = step PickUp otherDrop.game
  check "an ordinary scroll survives a second pickup"
    (inPack 701 other2.game)

  let saved = gameFromJSON (gameToJSON out1.game)
  check "a save round trip keeps the found list"
    (case saved of
       Just g' => gameDigest g' == gameDigest out1.game
       Nothing => False)

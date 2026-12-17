||| Poison potion tests.
|||
||| The original poison drains strength and clears hallucination.  A ring
||| of sustain strength blocks the drain, but the head still clears and
||| the plain case only says that the player feels weaker.
module PotionTest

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

hasMessage : String -> Outcome -> Bool
hasMessage text out = any (\m => m.text == text) out.messages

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

withStatus : StatusKind -> Int32 -> Game -> Game
withStatus k turns g =
  let p : Player
      p = { statuses := MkStatus k turns :: g.player.statuses } g.player
  in { player := p } g

poison : ItemId -> Item
poison iid = MkItem iid (Potion PotionPoison) InPack 1 0 False 0 False 0

sustainRing : ItemId -> Item
sustainRing iid = MkItem iid (Ring RingSustainStrength) InPack 1 0 False 0 False 0

base : Game
base = withoutMonsters sampleGame

public export
run : IO ()
run = do
  let outPlain = step (Quaff 700) (addToPack [poison 700] base)
  check "plain poison only says the player feels weaker"
    (hasMessage "You feel weaker." outPlain
     && not (hasMessage "You feel weaker and your head clears." outPlain)
     && outPlain.game.player.strength < base.player.strength)

  let gHall = withStatus Hallucinating 850 (addToPack [poison 701] base)
      outHall = step (Quaff 701) gHall
  check "poison clears hallucination and says so"
    (not (hasStatus Hallucinating outHall.game.player)
     && hasMessage "You feel weaker and your head clears." outHall)

  let gRing0 = addToPack [sustainRing 702] base
      gRing = (step (PutOnRing 702) gRing0).game
      gSust = addToPack [poison 703] gRing
      outSust = step (Quaff 703) gSust
  check "a sustain ring keeps strength"
    (outSust.game.player.strength == gSust.player.strength
     && hasMessage "You feel a little sick, but your strength holds." outSust)

  let gSustHall = withStatus Hallucinating 850
                    (addToPack [poison 704] gRing)
      outSustHall = step (Quaff 704) gSustHall
  check "a sustain ring still clears hallucination"
    (not (hasStatus Hallucinating outSustHall.game.player)
     && outSustHall.game.player.strength == gSustHall.player.strength
     && hasMessage "You feel a little sick, but your strength holds."
          outSustHall
     && hasMessage "Everything looks normal again." outSustHall)

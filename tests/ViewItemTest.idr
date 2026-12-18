||| Sidebar floor-item detection tests.
|||
||| Kept in a separate module so the rc2 compiler stays below the
||| verification memory limit, as with the other focused test modules.
module ViewItemTest

import Data.List
import LambdaRogue.App.Model
import LambdaRogue.App.View
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Game
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Types
import System
import TermUI.Canvas
import TermUI.Frame
import TermUI.Input
import TermUI.Len

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

contains : String -> String -> Bool
contains needle hay = isInfixOf (unpack needle) (unpack hay)

renderLines : Len -> Len -> Model -> IO (List String)
renderLines w h m = do
  frame <- render (view m) w h
  frameLines frame

public export
run : IO ()
run = do
  canvas <- newCanvas (the Len 80) (the Len 22)
  let hiddenDagger = MkItem 30 (Weapon Dagger) (OnFloor 1 (MkCoord 47 8))
                             1 0 False 0 False 0
      hiddenPotion = MkItem 32 (Potion PotionHealing)
                             (OnFloor 1 (MkCoord 47 8)) 1 0 False 0 False 0
      hiddenFood = MkItem 33 (Food FoodRation)
                            (OnFloor 1 (MkCoord 47 8)) 1 0 False 0 False 0
      withStatus : StatusKind -> Game -> Game
      withStatus k g =
        let p : Player
            p = { statuses := MkStatus k 5 :: g.player.statuses } g.player
        in { player := p } g
      detectionModel : Game -> Model
      detectionModel g =
        { width := 120, height := 40 } (initModel canvas g)
      gUndetected : Game
      gUndetected = { items := [hiddenDagger, hiddenFood, hiddenPotion] }
                      sampleGame
      gMagicDetected : Game
      gMagicDetected = withStatus DetectMagic gUndetected
      gFoodSource : Game
      gFoodSource = { items := [hiddenDagger, hiddenPotion, hiddenFood] }
                      sampleGame
      gFoodDetected : Game
      gFoodDetected = withStatus DetectFood gFoodSource
  undetectedLines <- renderLines 120 40 (detectionModel gUndetected)
  magicDetectedLines <- renderLines 120 40 (detectionModel gMagicDetected)
  foodDetectedLines <- renderLines 120 40 (detectionModel gFoodDetected)
  let potionName = itemDisplayNameIn gMagicDetected hiddenPotion
      foodName = itemDisplayNameIn gFoodDetected hiddenFood
  check "the sidebar hides undetected floor magic items and food"
    (any (\l => contains "Item: none" l) undetectedLines
     && not (any (\l => contains potionName l) undetectedLines)
     && not (any (\l => contains foodName l) undetectedLines)
     && not (any (\l => contains "dagger" l) undetectedLines))
  check "the sidebar lists a detected magic item but not food or ordinary items"
    (any (\l => contains ("Item: " ++ potionName ++ " (47, 8)") l)
         magicDetectedLines
     && not (any (\l => contains foodName l) magicDetectedLines)
     && not (any (\l => contains "dagger" l) magicDetectedLines))
  check "the sidebar lists a detected food item but not magic or ordinary items"
    (any (\l => contains ("Item: " ++ foodName ++ " (47, 8)") l)
         foodDetectedLines
     && not (any (\l => contains potionName l) foodDetectedLines)
     && not (any (\l => contains "dagger" l) foodDetectedLines))
  putStrLn "view item tests passed"

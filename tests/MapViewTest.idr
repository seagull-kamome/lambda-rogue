||| Pure map-presentation tests: overlays, FOV filtering and dimming.
module MapViewTest

import Data.List
import Data.Maybe
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Dungeon
import LambdaRogue.Core.Fov
import LambdaRogue.Core.Item
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Types
import LambdaRogue.UI.MapView
import System
import TermUI.Style

check : String -> Bool -> IO ()
check name ok =
  if ok
     then putStrLn ("ok   " ++ name)
     else do
       putStrLn ("FAIL " ++ name)
       exitFailure

contains : String -> String -> Bool
contains needle hay = isInfixOf (unpack needle) (unpack hay)

moveFov : Coord -> Game -> Game
moveFov c g =
  let lvl0 = currentLevel g
      vis = compute lvl0.tiles lvl0.rooms c
      explored = union lvl0.explored vis
      lvl : Level
      lvl = { explored := explored } lvl0
      p : Player
      p = { pos := c } g.player
      g1 : Game
      g1 = updateCurrentLevel (const lvl) g
  in { visible := vis, player := p } g1

public export
run : IO ()
run = do
  let g0 = sampleGame
      start = MkCoord 4 5
      itemPos = MkCoord 7 5
      monsterPos = MkCoord 36 5

  check "the player is drawn as @"
    (case cellFor g0 start Floor of
       Just c => c.glyph == '@' && c.style == playerStyle
       Nothing => False)
  check "a visible item is drawn"
    (case cellFor g0 itemPos Floor of
       Just c => c.glyph == '%'
       Nothing => False)
  check "a secret door is drawn as a wall"
    (tileGlyph (Door Secret) == '#')
  check "a secret door uses the wall style"
    (tileStyle (Door Secret) == tileStyle Rock)
  check "an unexplored monster is not drawn"
    (isNothing (cellFor g0 monsterPos Floor))
  check "an unexplored cell is not in mapCells"
    (not (any (\(x, y, _) => x == 36 && y == 5) (mapCells g0)))
  check "mapCells covers exactly the explored cells"
    (length (mapCells g0) == count (currentLevel g0).explored)
  check "mapCells contains the player"
    (elem (4, 5, MkCell '@' playerStyle) (mapCells g0))

  let gRoom = moveFov (MkCoord 31 5) g0
  check "a visible monster is drawn"
    (case cellFor gRoom monsterPos Floor of
       Just c => c.glyph == 'K'
       Nothing => False)

  let mimicMonster = MkMonster 5 Xeroc monsterPos 10 10 Asleep
                              [MkStatus Mimicking 1]
      lvlMimic : Level
      lvlMimic = { monsters := [mimicMonster] } (currentLevel gRoom)
      gMimic : Game
      gMimic = updateCurrentLevel (const lvlMimic) gRoom
      disguise = mimicKindFor 5
  check "a mimicking xeroc is drawn as its disguise"
    (case cellFor gMimic monsterPos Floor of
       Just c => c.glyph == itemGlyph disguise && c.style == itemStyle
       Nothing => False)
  check "a mimicking xeroc is named as its disguise"
    (case describeCell gMimic monsterPos of
       Just text => contains (mimicDisplayName gMimic mimicMonster) text
                    && not (contains "xeroc" text)
       Nothing => False)
  let revealed = { statuses := [] } mimicMonster
      lvlRevealed : Level
      lvlRevealed = { monsters := [revealed] } (currentLevel gRoom)
      gRevealed : Game
      gRevealed = updateCurrentLevel (const lvlRevealed) gRoom
  check "a revealed xeroc is drawn as X"
    (case cellFor gRevealed monsterPos Floor of
       Just c => c.glyph == 'X'
       Nothing => False)

  let phantom = MkMonster 14 Phantom monsterPos 10 10 Awake []
      lvlPhantom : Level
      lvlPhantom = { monsters := [phantom] } (currentLevel gRoom)
      gPhantom : Game
      gPhantom = updateCurrentLevel (const lvlPhantom) gRoom
  check "an invisible monster is hidden"
    (case cellFor gPhantom monsterPos Floor of
       Just c => c.glyph == '.'
       Nothing => False)
  let phantomCancelled = { statuses := [MkStatus Cancelled 1] } phantom
      lvlPhantomCancelled : Level
      lvlPhantomCancelled =
        { monsters := [phantomCancelled] } (currentLevel gRoom)
      gPhantomCancelled : Game
      gPhantomCancelled = updateCurrentLevel (const lvlPhantomCancelled) gRoom
  check "a cancelled phantom is visible"
    (case cellFor gPhantomCancelled monsterPos Floor of
       Just c => c.glyph == 'P'
       Nothing => False)
  check "remembered terrain is dimmed"
    (case cellFor gRoom (MkCoord 5 5) Floor of
       Just c => c.glyph == '.' && hasAttr Dim c.style
       Nothing => False)
  let rememberedTrap = MkTrap (MkCoord 8 5) ArrowTrap True
      hiddenTrap = MkTrap (MkCoord 9 5) Sleep False
      lvlTrap : Level
      lvlTrap = { traps := [rememberedTrap, hiddenTrap] } (currentLevel gRoom)
      gTrap : Game
      gTrap = updateCurrentLevel (const lvlTrap) gRoom
  check "a revealed trap stays on the remembered map"
    (case (cellFor gTrap (MkCoord 8 5) Floor, cellFor gTrap (MkCoord 9 5) Floor) of
       (Just revealedCell, Just hiddenCell) =>
         revealedCell.glyph == '^' && hasAttr Dim revealedCell.style
         && hiddenCell.glyph == '.' && hasAttr Dim hiddenCell.style
       _ => False)
  check "hovering a remembered trap names only revealed traps"
    (case (describeCell gTrap (MkCoord 8 5), describeCell gTrap (MkCoord 9 5)) of
       (Just revealedText, Just hiddenText) =>
         contains "trap" revealedText && not (contains "trap" hiddenText)
       _ => False)
  check "currently visible terrain is not dimmed"
    (case cellFor gRoom (MkCoord 32 5) Floor of
       Just c => c.glyph == '.' && not (hasAttr Dim c.style)
       Nothing => False)

  let amulet = MkItem 9 Amulet (OnFloor 1 (MkCoord 8 5)) 1 0 False 0 False 0
      gAmulet = { items := [amulet] } g0
  check "the amulet is drawn as a quote"
    (case cellFor gAmulet (MkCoord 8 5) Floor of
       Just c => c.glyph == '"'
       Nothing => False)

  let scrollItem = MkItem 10 (Scroll ScrollMagicMapping) (OnFloor 1 (MkCoord 8 5)) 1 0 False 0 False 0
      wandItem = MkItem 11 (Wand WandLightning) (OnFloor 1 (MkCoord 9 5)) 1 0 False 5 False 0
      ringItem = MkItem 12 (Ring RingProtection) (OnFloor 1 (MkCoord 10 5)) 1 0 False 0 False 0
      gKinds = { items := [scrollItem, wandItem, ringItem] } g0
  check "a scroll is drawn as a question mark"
    (case cellFor gKinds (MkCoord 8 5) Floor of
       Just c => c.glyph == '?'
       Nothing => False)
  check "a wand is drawn as a slash"
    (case cellFor gKinds (MkCoord 9 5) Floor of
       Just c => c.glyph == '/'
       Nothing => False)
  check "a ring is drawn as an equals sign"
    (case cellFor gKinds (MkCoord 10 5) Floor of
       Just c => c.glyph == '='
       Nothing => False)

  let gRemembered = moveFov (MkCoord 20 8) gRoom
  check "a remembered monster is hidden without detection"
    (case cellFor gRemembered monsterPos Floor of
       Just c => c.glyph == '.'
       Nothing => False)
  let pDetect : Player
      pDetect = { statuses := [MkStatus DetectMonsters 5] }
                  gRemembered.player
      gDetect : Game
      gDetect = { player := pDetect } gRemembered
  check "detect monsters reveals remembered monsters"
    (case cellFor gDetect monsterPos Floor of
       Just c => c.glyph == 'K' && c.style == detectedMonsterStyle
       Nothing => False)
  check "hovering a remembered monster names it only when detected"
    (case (describeCell gRemembered monsterPos,
           describeCell gDetect monsterPos) of
       (Just plain, Just detected) =>
         not (contains "kestrel" plain) && contains "kestrel" detected
       _ => False)
  let rememberedPhantom = MkMonster 9 Phantom monsterPos 10 10 Chasing []
      lvlRememberedPhantom : Level
      lvlRememberedPhantom =
        { monsters := [rememberedPhantom] } (currentLevel gDetect)
      gDetectedPhantom : Game
      gDetectedPhantom = updateCurrentLevel (const lvlRememberedPhantom) gDetect
  check "detected hover still hides a concealed invisible monster"
    (case (cellFor gDetectedPhantom monsterPos Floor,
           describeCell gDetectedPhantom monsterPos) of
       (Just c, Just text) => c.glyph == '.' && not (contains "phantom" text)
       _ => False)

  let unexploredPos = MkCoord 78 20
      deepMonster = MkMonster 7 Kestrel unexploredPos 4 4 Awake []
      lvlDeep : Level
      lvlDeep = { monsters := [deepMonster] } (currentLevel gRoom)
      gDeep : Game
      gDeep = updateCurrentLevel (const lvlDeep) gRoom
      pDeep : Player
      pDeep = { statuses := [MkStatus DetectMonsters 5] } gDeep.player
      gDeepDetect : Game
      gDeepDetect = { player := pDeep } gDeep
  check "an unexplored monster is hidden without detection"
    (isNothing (cellFor gDeep unexploredPos Floor))
  check "detect monsters reveals monsters in unexplored cells"
    (case cellFor gDeepDetect unexploredPos Floor of
       Just c => c.glyph == 'K' && c.style == detectedMonsterStyle
       Nothing => False)

  let deepPhantom = MkMonster 8 Phantom unexploredPos 10 10 Chasing []
      lvlPhantom : Level
      lvlPhantom = { monsters := [deepPhantom] } (currentLevel gRoom)
      gPhantom : Game
      gPhantom = updateCurrentLevel (const lvlPhantom) gRoom
      pPhantom : Player
      pPhantom = { statuses := [MkStatus DetectMonsters 5] } gPhantom.player
      gPhantomDetect : Game
      gPhantomDetect = { player := pPhantom } gPhantom
  check "detect monsters keeps an invisible monster hidden"
    (isNothing (cellFor gPhantomDetect unexploredPos Floor))

  check "remembered food is hidden without detection"
    (case cellFor gRoom (MkCoord 7 5) Floor of
       Just c => c.glyph == '.'
       Nothing => False)
  let pFood : Player
      pFood = { statuses := [MkStatus DetectFood 5] } gRoom.player
      gFood : Game
      gFood = { player := pFood } gRoom
  check "detect food reveals remembered food"
    (case cellFor gFood (MkCoord 7 5) Floor of
       Just c => c.glyph == '%' && c.style == detectedItemStyle
       Nothing => False)

  let magicPotion = newItem 20 (Potion PotionHealing)
                            (OnFloor 1 (MkCoord 7 5))
      gMagicItem : Game
      gMagicItem = { items := [magicPotion] } gRoom
      pMagic : Player
      pMagic = { statuses := [MkStatus DetectMagic 5] } gMagicItem.player
      gMagic : Game
      gMagic = { player := pMagic } gMagicItem
  check "remembered magic items are hidden without magic detection"
    (case cellFor gMagicItem (MkCoord 7 5) Floor of
       Just c => c.glyph == '.'
       Nothing => False)
  check "detect magic reveals remembered magic items"
    (case cellFor gMagic (MkCoord 7 5) Floor of
       Just c => c.glyph == '!' && c.style == detectedItemStyle
       Nothing => False)
  let ordinary = newItem 21 (Weapon Dagger) (OnFloor 1 (MkCoord 7 5))
      gOrdinaryItem : Game
      gOrdinaryItem = { items := [ordinary] } gRoom
      pOrdinary : Player
      pOrdinary = { statuses := [MkStatus DetectMagic 5] }
                    gOrdinaryItem.player
      gOrdinary : Game
      gOrdinary = { player := pOrdinary } gOrdinaryItem
  check "detect magic does not reveal ordinary items"
    (case cellFor gOrdinary (MkCoord 7 5) Floor of
       Just c => c.glyph == '.'
       Nothing => False)

  let magicName = itemDisplayNameIn gMagic magicPotion
      ordinaryName = itemDisplayNameIn gOrdinary ordinary
  check "hovering remembered items names only detected ones"
    (case (describeCell gMagic (MkCoord 7 5),
           describeCell gOrdinary (MkCoord 7 5),
           describeCell gFood (MkCoord 7 5),
           describeCell gRoom (MkCoord 7 5)) of
       (Just magicText, Just ordinaryText, Just foodText, Just plainText) =>
         contains magicName magicText
         && not (contains ordinaryName ordinaryText)
         && not (contains magicName ordinaryText)
         && contains "some food" foodText
         && not (contains "some food" plainText)
       _ => False)

  let deepPotionItem = newItem 30 (Potion PotionHealing)
                                (OnFloor 1 unexploredPos)
      gDeepPotion : Game
      gDeepPotion = { items := [deepPotionItem] } gRoom
  check "an unexplored magic item is hidden without detection"
    (isNothing (cellFor gDeepPotion unexploredPos Floor))
  let pDeepMagic : Player
      pDeepMagic = { statuses := [MkStatus DetectMagic 5] }
                     gDeepPotion.player
      gDeepMagic : Game
      gDeepMagic = { player := pDeepMagic } gDeepPotion
  check "detect magic reveals magic items in unexplored cells"
    (case cellFor gDeepMagic unexploredPos Floor of
       Just c => c.glyph == '!' && c.style == detectedItemStyle
       Nothing => False)

  let deepFoodItem = newItem 31 (Food FoodRation)
                              (OnFloor 1 unexploredPos)
      gDeepFood : Game
      gDeepFood = { items := [deepFoodItem] } gRoom
      pDeepFood : Player
      pDeepFood = { statuses := [MkStatus DetectFood 5] }
                    gDeepFood.player
      gDeepFoodDetect : Game
      gDeepFoodDetect = { player := pDeepFood } gDeepFood
  check "detect food reveals food in unexplored cells"
    (case cellFor gDeepFoodDetect unexploredPos Floor of
       Just c => c.glyph == '%' && c.style == detectedItemStyle
       Nothing => False)

  let deepDagger = newItem 32 (Weapon Dagger) (OnFloor 1 unexploredPos)
      gDeepDagger : Game
      gDeepDagger = { items := [deepDagger] } gRoom
      pDeepDagger : Player
      pDeepDagger = { statuses := [MkStatus DetectMagic 5] }
                      gDeepDagger.player
      gDeepDaggerDetect : Game
      gDeepDaggerDetect = { player := pDeepDagger } gDeepDagger
  check "detect magic does not reveal ordinary items in unexplored cells"
    (isNothing (cellFor gDeepDaggerDetect unexploredPos Floor))

  let magicCarrier = MkMonster 11 Orc monsterPos 10 10 Asleep []
      carriedPotion = newItem 22 (Potion PotionHealing) (CarriedBy 11)
      lvlCarrier : Level
      lvlCarrier = { monsters := [magicCarrier] } (currentLevel gRoom)
      gCarrier0 : Game
      gCarrier0 = updateCurrentLevel (const lvlCarrier) gRoom
      gCarrier : Game
      gCarrier = { items := carriedPotion :: gCarrier0.items } gCarrier0
      pCarrier : Player
      pCarrier = { statuses := [MkStatus DetectMagic 5] } gCarrier.player
      gCarrierDetect : Game
      gCarrierDetect = { player := pCarrier } gCarrier
  check "magic detection marks a monster carrying magic"
    (case cellFor gCarrierDetect monsterPos Floor of
       Just c => c.glyph == '$' && c.style == detectedItemStyle
       Nothing => False)

  let carriedName = itemDisplayNameIn gCarrierDetect carriedPotion
  check "hovering a detected carrier names it and the carried item"
    (case (describeCell gCarrier monsterPos,
           describeCell gCarrierDetect monsterPos) of
       (Just plain, Just detected) =>
         not (contains carriedName plain)
         && contains "orc" detected
         && contains carriedName detected
       _ => False)

  let gCarrierRemembered = moveFov (MkCoord 20 8) gCarrier
      pCarrierRemembered : Player
      pCarrierRemembered =
        { statuses := [MkStatus DetectMagic 5] }
          gCarrierRemembered.player
      gCarrierRememberedMagic : Game
      gCarrierRememberedMagic = { player := pCarrierRemembered }
                                  gCarrierRemembered
      rememberedCarriedName =
        itemDisplayNameIn gCarrierRememberedMagic carriedPotion
  check "hovering a remembered carrier names only the detected item"
    (case (cellFor gCarrierRememberedMagic monsterPos Floor,
           describeCell gCarrierRemembered monsterPos,
           describeCell gCarrierRememberedMagic monsterPos) of
       (Just cell, Just plain, Just detected) =>
         cell.glyph == '$' && cell.style == detectedItemStyle
         && not (contains rememberedCarriedName plain)
         && not (contains "orc" plain)
         && contains rememberedCarriedName detected
         && not (contains "orc" detected)
       _ => False)

  let carriedDagger = newItem 23 (Weapon Dagger) (CarriedBy 11)
      gCarrierDagger : Game
      gCarrierDagger = { items := carriedDagger :: gCarrier0.items }
                         gCarrier0
      pCarrierDagger : Player
      pCarrierDagger = { statuses := [MkStatus DetectMagic 5] }
                         gCarrierDagger.player
      gCarrierDaggerDetect : Game
      gCarrierDaggerDetect = { player := pCarrierDagger } gCarrierDagger
      daggerName = itemDisplayNameIn gCarrierDaggerDetect carriedDagger
  check "magic detection hover ignores a nonmagical carried item"
    (case (cellFor gCarrierDaggerDetect monsterPos Floor,
           describeCell gCarrierDaggerDetect monsterPos) of
       (Just cell, Just text) =>
         cell.glyph == 'O' && not (contains daggerName text)
       _ => False)

  let carrierPhantom = MkMonster 12 Phantom monsterPos 10 10 Awake []
      lvlCarrierPhantom : Level
      lvlCarrierPhantom =
        { monsters := [carrierPhantom] } (currentLevel gRoom)
      carriedRing = newItem 24 (Ring RingProtection) (CarriedBy 12)
      gPhantomCarrier0 : Game
      gPhantomCarrier0 = updateCurrentLevel (const lvlCarrierPhantom) gRoom
      gPhantomCarrier : Game
      gPhantomCarrier =
        { items := carriedRing :: gPhantomCarrier0.items } gPhantomCarrier0
      pPhantomCarrier : Player
      pPhantomCarrier =
        { statuses := [MkStatus DetectMagic 5] } gPhantomCarrier.player
      gPhantomCarrierMagic : Game
      gPhantomCarrierMagic = { player := pPhantomCarrier } gPhantomCarrier
      phantomRingName = itemDisplayNameIn gPhantomCarrierMagic carriedRing
  check "hovering a concealed phantom's magic item shows only the item"
    (case (cellFor gPhantomCarrierMagic monsterPos Floor,
           describeCell gPhantomCarrierMagic monsterPos) of
       (Just cell, Just text) =>
         cell.glyph == '$' && cell.style == detectedItemStyle
         && contains phantomRingName text
         && not (contains "phantom" text)
       _ => False)

  let stalker = MkMonster 5 Phantom monsterPos 10 10 Chasing []
      lvlStalker : Level
      lvlStalker = { monsters := [stalker] } (currentLevel gRoom)
      gStalker : Game
      gStalker = updateCurrentLevel (const lvlStalker) gRoom
  check "a distant invisible phantom is hidden"
    (case cellFor gStalker monsterPos Floor of
       Just c => c.glyph == '.'
       Nothing => False)

  let gAdjacent = moveFov (MkCoord 35 5) gStalker
  check "an adjacent invisible phantom is revealed"
    (case cellFor gAdjacent monsterPos Floor of
       Just c => c.glyph == 'P'
       Nothing => False)

  let pSee : Player
      pSee = { statuses := MkStatus SeeInvisible 5 :: gStalker.player.statuses }
               gStalker.player
      gSee : Game
      gSee = { player := pSee } gStalker
  check "see invisible reveals a distant stalker"
    (case cellFor gSee monsterPos Floor of
       Just c => c.glyph == 'P'
       Nothing => False)

  let ring = MkItem 13 (Ring RingSeeInvisible) InPack 1 0 False 0 False 0
      pRing : Player
      pRing = { inventory := [13], leftRing := Just 13 } gStalker.player
      gRing : Game
      gRing = { player := pRing, items := ring :: gStalker.items } gStalker
  check "a ring of see invisible reveals a distant stalker"
    (case cellFor gRing monsterPos Floor of
       Just c => c.glyph == 'P'
       Nothing => False)

  let mini = minimapRows sampleGame
  check "the minimap has 8 rows" (length mini == 8)
  check "each minimap row is 36 columns"
    (all (\r => length (unpack r) == 36) mini)
  check "the minimap marks the player"
    (any (\r => elem '@' (unpack r)) mini)
  check "the minimap shows explored stairs"
    (any (\r => elem '<' (unpack r)) mini)

  let miniSmall = minimapRowsWith 10 4 sampleGame
  check "the minimap can be resized"
    (length miniSmall == 4
     && all (\r => length (unpack r) == 10) miniSmall)

  let lvlHidden : Level
      lvlHidden = { explored := empty } (currentLevel sampleGame)
      gHidden : Game
      gHidden = updateCurrentLevel (const lvlHidden) sampleGame
      hiddenChars : List Char
      hiddenChars = concatMap unpack (minimapRows gHidden)
  check "the minimap hides unexplored cells"
    (length (filter (== '@') hiddenChars) == 1
     && all (\c => c == ' ' || c == '@') hiddenChars)

  let gSeen = moveFov (MkCoord 31 5) sampleGame
  check "the minimap never shows monsters"
    (not (any (\r => elem 'K' (unpack r)) (minimapRows gSeen)))

  putStrLn "map view tests passed"

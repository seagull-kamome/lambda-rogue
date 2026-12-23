||| Seeded dungeon generation.
|||
||| The generator uses the classic 3x3 room-slot layout: each slot gets a
||| rectangular room, and adjacent rooms are joined by L-shaped corridors.
||| All randomness comes from `Rng`, so the same seed produces the same
||| level, monsters, items and traps.
module LambdaRogue.Core.Dungeon

import Data.List
import Data.Maybe
import Data.Vect
import LambdaRogue.Core.Bitset
import LambdaRogue.Core.Fov
import LambdaRogue.Core.Geometry
import LambdaRogue.Core.Item
import LambdaRogue.Core.Message
import LambdaRogue.Core.Monster
import LambdaRogue.Core.Rng
import LambdaRogue.Core.Types

%default covering

slotW, slotH : Int32
slotW = 26
slotH = 7

||| A uniformly distributed integer in `lo .. hi` (inclusive).
randInt : Int32 -> Int32 -> Rng -> (Int32, Rng)
randInt lo hi g =
  if hi <= lo
     then (lo, g)
     else let (v, g') = uniform (cast (hi - lo + 1)) g
          in (lo + cast v, g')

carveRect : Coord -> Int32 -> Int32 -> Tile -> Grid -> Grid
carveRect (MkCoord x0 y0) w h t g =
  foldl (\acc, xy => setTile (uncurry MkCoord xy) t acc) g
    [(x, y) | x <- range x0 (x0 + w - 1), y <- range y0 (y0 + h - 1)]

public export
roomCenter : Room -> Coord
roomCenter r = MkCoord (r.x + r.w `div` 2) (r.y + r.h `div` 2)

public export
roomCells : Room -> List Coord
roomCells r =
  [MkCoord x y | x <- range r.x (r.x + r.w - 1),
                 y <- range r.y (r.y + r.h - 1)]

public export
allRoomCells : List Room -> List Coord
allRoomCells = concatMap roomCells

public export
roomsOverlap : Room -> Room -> Bool
roomsOverlap a b =
  not (a.x + a.w <= b.x || b.x + b.w <= a.x
       || a.y + a.h <= b.y || b.y + b.h <= a.y)

genRoom : Int32 -> Int32 -> Rng -> (Room, Rng)
genRoom sx sy g0 =
  let (w, g1) = randInt 4 10 g0
      (h, g2) = randInt 3 5 g1
      (x, g3) = randInt (sx + 1) (sx + slotW - 1 - w) g2
      (y, g4) = randInt (sy + 1) (sy + slotH - 1 - h) g3
      (dark, g5) = chance 20 g4
  in (MkRoom x y w h dark, g5)

slotCoords : List (Int32, Int32)
slotCoords =
  [(1 + c * slotW, 1 + r * slotH) | r <- range 0 2, c <- range 0 2]

genRooms : Rng -> (List Room, Rng)
genRooms g = go slotCoords g []
  where
    go : List (Int32, Int32) -> Rng -> List Room -> (List Room, Rng)
    go [] g acc = (reverse acc, g)
    go ((sx, sy) :: rest) g acc =
      let (r, g') = genRoom sx sy g
      in go rest g' (r :: acc)

carveRooms : List Room -> Grid -> Grid
carveRooms rs g =
  foldl (\acc, r => carveRect (MkCoord r.x r.y) r.w r.h Floor acc) g rs

carveCell : Coord -> Grid -> Grid
carveCell c g =
  case tileAt g c of
    Just Rock => setTile c Corridor g
    _ => g

carveH : Int32 -> Int32 -> Int32 -> Grid -> Grid
carveH x0 x1 y g =
  foldl (\acc, x => carveCell (MkCoord x y) acc) g
    (range (min x0 x1) (max x0 x1))

carveV : Int32 -> Int32 -> Int32 -> Grid -> Grid
carveV x y0 y1 g =
  foldl (\acc, y => carveCell (MkCoord x y) acc) g
    (range (min y0 y1) (max y0 y1))

setDoor : Coord -> Grid -> Grid
setDoor c g =
  case tileAt g c of
    Just Rock => setTile c (Door Closed) g
    _ => g

withinX, withinY : Room -> Int32 -> Bool
withinX r x = x >= r.x && x < r.x + r.w
withinY r y = y >= r.y && y < r.y + r.h

||| Join two rooms in the same row.  The corridor leaves the first room
||| horizontally, then turns vertically inside the second room's slot.
connectH : Room -> Room -> Grid -> Grid
connectH a b g0 =
  let ac = roomCenter a
      bc = roomCenter b
      ay = ac.y
      bx = bc.x
      g1 = setDoor (MkCoord (a.x + a.w) ay) g0
      g2 = if withinY b ay
              then setDoor (MkCoord (b.x - 1) ay) g1
              else if ay < b.y
                      then setDoor (MkCoord bx (b.y - 1)) g1
                      else setDoor (MkCoord bx (b.y + b.h)) g1
      g3 = carveH ac.x bx ay g2
      g4 = carveV bx ay bc.y g3
  in g4

||| Join two rooms in the same column, mirroring `connectH`.
connectV : Room -> Room -> Grid -> Grid
connectV a c g0 =
  let ac = roomCenter a
      cc = roomCenter c
      ax = ac.x
      cy = cc.y
      g1 = setDoor (MkCoord ax (a.y + a.h)) g0
      g2 = if withinX c ax
              then setDoor (MkCoord ax (c.y - 1)) g1
              else if ax < c.x
                      then setDoor (MkCoord (c.x - 1) cy) g1
                      else setDoor (MkCoord (c.x + c.w) cy) g1
      g3 = carveV ax ac.y cy g2
      g4 = carveH ax cc.x cy g3
  in g4

connectAll : List Room -> Grid -> Grid
connectAll [r0, r1, r2, r3, r4, r5, r6, r7, r8] g =
  let g1 = connectH r0 r1 g
      g2 = connectH r1 r2 g1
      g3 = connectV r0 r3 g2
      g4 = connectV r1 r4 g3
      g5 = connectV r2 r5 g4
      g6 = connectH r3 r4 g5
      g7 = connectH r4 r5 g6
      g8 = connectV r3 r6 g7
      g9 = connectV r4 r7 g8
      g10 = connectV r5 r8 g9
      g11 = connectH r6 r7 g10
      g12 = connectH r7 r8 g11
  in g12
connectAll _ g = g

||| The two door cells `connectH` tries to place, in construction order.
connectHDoors : Room -> Room -> List Coord
connectHDoors a b =
  let ac = roomCenter a
      bc = roomCenter b
      ay = ac.y
      bx = bc.x
      second = if withinY b ay
                  then MkCoord (b.x - 1) ay
                  else if ay < b.y
                          then MkCoord bx (b.y - 1)
                          else MkCoord bx (b.y + b.h)
  in [MkCoord (a.x + a.w) ay, second]

||| The two door cells `connectV` tries to place, in construction order.
connectVDoors : Room -> Room -> List Coord
connectVDoors a c =
  let ac = roomCenter a
      cc = roomCenter c
      ax = ac.x
      cy = cc.y
      second = if withinX c ax
                  then MkCoord ax (c.y - 1)
                  else if ax < c.x
                          then MkCoord (c.x - 1) cy
                          else MkCoord (c.x + c.w) cy
  in [MkCoord ax (a.y + a.h), second]

||| The door coordinates in the order `connectAll` builds them.  The
||| original `door()` rolls for secret doors while the corridor is being
||| constructed, so the secret-door draws follow this order, not a
||| row-major scan of the finished map.
public export
doorOrder : List Room -> List Coord
doorOrder [r0, r1, r2, r3, r4, r5, r6, r7, r8] =
  connectHDoors r0 r1 ++ connectHDoors r1 r2
  ++ connectVDoors r0 r3 ++ connectVDoors r1 r4 ++ connectVDoors r2 r5
  ++ connectHDoors r3 r4 ++ connectHDoors r4 r5
  ++ connectVDoors r3 r6 ++ connectVDoors r4 r7 ++ connectVDoors r5 r8
  ++ connectHDoors r6 r7 ++ connectHDoors r7 r8
doorOrder _ = []

pickCoord : List Coord -> Rng -> (Coord, Rng)
pickCoord cs g =
  case pick cs g of
    (Just c, g') => (c, g')
    (Nothing, g') => (MkCoord 1 1, g')

removeCoords : List Coord -> List Coord -> List Coord
removeCoords cs removed =
  foldl (\acc, c => filter (/= c) acc) cs removed

walkableAt : Grid -> Coord -> Bool
walkableAt g c = maybe False walkable (tileAt g c)

||| Turn ordinary doors into secret doors with the 5.4.4 `door()` rule.
||| The original rolls `rnd(10)` for every door while the corridor is
||| being built; when `rnd(10) + 1 < level` it rolls `rnd(5)` and makes
||| the door secret on a zero.  A secret door looks like rock to the
||| player until `Search` reveals it as a closed door.  The caller passes
||| the construction order from `doorOrder`; cells that are no longer
||| closed doors (a corridor crossed them, or two connections met) are
||| dropped before any roll.
public export
concealDoors : Depth -> List Coord -> Grid -> Rng -> (Grid, Rng)
concealDoors depth order g0 rng0 =
  let doors = filter (\c => tileAt g0 c == Just (Door Closed)) (nub order)
      conceal : (Grid, Rng) -> Coord -> (Grid, Rng)
      conceal (g, rng) c =
        let (depthRoll, rng1) = uniform 10 rng
        in if depthRoll + 1 < cast depth
              then let (secretRoll, rng2) = uniform 5 rng1
                   in if secretRoll == 0
                         then (setTile c (Door Secret) g, rng2)
                         else (g, rng2)
              else (g, rng1)
  in foldl conceal (g0, rng0) doors

public export
allWalkableCells : Grid -> List Coord
allWalkableCells g =
  [MkCoord x y | y <- range 0 21, x <- range 0 79,
                 walkableAt g (MkCoord x y)]

trapKinds : List TrapKind
trapKinds = [TrapDoor, ArrowTrap, Sleep, Bear, Teleport, DartTrap, Rust, Mysterious]

||| Trap density from the 5.4.4 `new_level()`: one roll decides whether
||| the level has traps (`rnd(10) < depth`), then `rnd(depth / 4) + 1`
||| traps are placed, capped at ten.  Depths 1-9 only sometimes have a
||| trap; depths 10 and deeper always have at least one.
spawnTraps : Depth -> List Coord -> Rng -> (List Trap, Rng)
spawnTraps depth candidates g0 =
  let (appears, g1) = uniform 10 g0
  in if appears < cast depth
        then let (extra, g2) = uniform (cast (depth `div` 4)) g1
                 count = min 10 (cast extra + 1)
             in go count candidates g2 []
        else ([], g1)
  where
    go : Nat -> List Coord -> Rng -> List Trap -> (List Trap, Rng)
    go Z _ g acc = (reverse acc, g)
    go (S k) [] g acc = (reverse acc, g)
    go (S k) cs g acc =
      let (kindOpt, g1) = pick trapKinds g
          (coordOpt, g2) = pick cs g1
      in case (kindOpt, coordOpt) of
           (Just kind, Just c) =>
             let trap : Trap
                 trap = MkTrap c kind False
                 cs' = filter (/= c) cs
             in go k cs' g2 (trap :: acc)
           _ => (reverse acc, g2)

itemPos : Item -> Coord
itemPos i =
  case i.location of
    OnFloor _ c => c
    InPack => MkCoord 0 0
    CarriedBy _ => MkCoord 0 0

public export
record GeneratedLevel where
  constructor MkGeneratedLevel
  level : Level
  items : List Item
  rng : Rng
  nextMonsterId : MonsterId
  nextItemId : ItemId
  noFood : Int32

setCarriedBy : MonsterId -> Item -> Item
setCarriedBy mid i = { location := CarriedBy mid } i

||| Give one monster its `m_carry` chance of a single ordinary object.
||| The original `give_pack()` runs on the deepest level reached; during a
||| normal descent that is exactly the newly generated level.  A monster
||| with 0% still consumes the hundred-sided roll, matching the original.
spawnOnePack : Depth -> Monster -> ItemId -> Int32 -> Rng
             -> (Maybe Item, ItemId, Int32, Rng)
spawnOnePack depth m nextId noFood g0 =
  let (carryRoll, g1) = uniform 100 g0
  in if carryRoll < cast (monsterCarry m.kind)
        then let (kindOpt, noFood1, g2) = randomItemKindWithFood noFood g1
             in case kindOpt of
                  Just kind =>
                    let (item, g3) = makeItem depth nextId kind m.pos g2
                    in (Just (setCarriedBy m.id item), nextId + 1, noFood1, g3)
                  Nothing => (Nothing, nextId, noFood1, g2)
        else (Nothing, nextId, noFood, g1)

public export
spawnMonsterPacks : Depth -> List Monster -> ItemId -> Int32 -> Rng
                  -> (List Item, ItemId, Int32, Rng)
spawnMonsterPacks depth [] nextId noFood g = ([], nextId, noFood, g)
spawnMonsterPacks depth (m :: ms) nextId noFood g0 =
  let (packOpt, nextId1, noFood1, g1) =
        spawnOnePack depth m nextId noFood g0
      (rest, nextId2, noFood2, g2) =
        spawnMonsterPacks depth ms nextId1 noFood1 g1
  in case packOpt of
       Just item => (item :: rest, nextId2, noFood2, g2)
       Nothing => (rest, nextId2, noFood2, g2)

||| Generate one level.  The caller supplies the next free monster and item
||| IDs so the whole run keeps unique IDs across levels.
public export
generateLevelWithFood : Depth -> MonsterId -> ItemId -> Int32 -> Rng
                      -> GeneratedLevel
generateLevelWithFood depth nextMonster nextItem noFood g0 =
  let (rooms, g1) = genRooms g0
      grid0 = the Grid (replicate 22 (replicate 80 Rock))
      grid1 = carveRooms rooms grid0
      grid2 = connectAll rooms grid1
      upRoom = fromMaybe (MkRoom 2 2 4 3 False) (head' rooms)
      downRoom = fromMaybe upRoom (last' rooms)
      (upPos, g2) = pickCoord (roomCells upRoom) g1
      (downPos, g3) = pickCoord (roomCells downRoom) g2
      grid3 = setTile upPos (Stairs Up) grid2
      grid4 = if depth < 26 then setTile downPos (Stairs Down) grid3 else grid3
      occupied0 = upPos :: (if depth < 26 then [downPos] else [])
      roomCandidates = removeCoords (allRoomCells rooms) occupied0
      (monsters, nextMonster', g4) =
        spawnMonsters depth roomCandidates nextMonster g3
      (packs, nextItemAfterPacks, noFoodAfterPacks, g4b) =
        spawnMonsterPacks depth monsters nextItem noFood g4
      occupied1 = occupied0 ++ map (.pos) monsters
      amuletCandidates = removeCoords (allRoomCells rooms) occupied1
      (amulets, nextItemAfterAmulet, g5) =
        if depth == 26
           then case pick amuletCandidates g4b of
                  (Just c, g') =>
                    let amulet : Item
                        amulet = MkItem nextItemAfterPacks Amulet
                                        (OnFloor depth c) 1 0 False 0 False 0
                        amulets' : List Item
                        amulets' = [amulet]
                    in (amulets', nextItemAfterPacks + 1, g')
                  (Nothing, g') => ([], nextItemAfterPacks, g')
           else ([], nextItemAfterPacks, g4b)
      amuletCells = map itemPos amulets
      itemCandidates = removeCoords (allRoomCells rooms) (occupied1 ++ amuletCells)
      noFoodForItems = noFoodAfterPacks + 1
      (items, nextItem', noFood', g6) =
        spawnItemsWithFood depth itemCandidates nextItemAfterAmulet
                           noFoodForItems g5
      occupied2 = occupied1 ++ amuletCells ++ map itemPos items
      trapCandidates = removeCoords (allWalkableCells grid4) occupied2
      (traps, g7) = spawnTraps depth trapCandidates g6
      (grid5, g8) = concealDoors depth (doorOrder rooms) grid4 g7
      downStairs = if depth < 26 then Just downPos else Nothing
      level : Level
      level = MkLevel depth grid5 empty rooms monsters traps
                       (Just upPos) downStairs
  in MkGeneratedLevel level (amulets ++ packs ++ items) g8 nextMonster' nextItem'
                       noFood'

||| Generate a level without food-priority state.  Fixtures use this
||| wrapper; a real run calls `generateLevelWithFood`.
public export
generateLevel : Depth -> MonsterId -> ItemId -> Rng -> GeneratedLevel
generateLevel depth nextMonster nextItem g0 =
  generateLevelWithFood depth nextMonster nextItem 0 g0

||| The hand-built M1 level, kept for presentation tests and as a stable
||| fixture for the movement/combat tests.
public export
sampleLevel : Level
sampleLevel =
  let g0 = replicate 22 (replicate 80 Rock)
      g1 = carveRect (MkCoord 2 2) 20 8 Floor g0
      g2 = carveRect (MkCoord 30 2) 20 8 Floor g1
      g3 = carveRect (MkCoord 22 5) 8 1 Corridor g2
      g4 = setTile (MkCoord 22 5) (Door Open) g3
      g5 = setTile (MkCoord 3 8) (Stairs Up) g4
      g6 = setTile (MkCoord 47 8) (Stairs Down) g5
      rooms = [MkRoom 2 2 20 8 False, MkRoom 30 2 20 8 False]
      monsters = [MkMonster 1 Kestrel (MkCoord 36 5) 4 4 Asleep []]
  in MkLevel 1 g6 empty rooms monsters []
             (Just (MkCoord 3 8)) (Just (MkCoord 47 8))

public export
sampleSeed : Bits64
sampleSeed = 0x5eed5eed5eed5eed

public export
sampleGameWithSeed : Bits64 -> Game
sampleGameWithSeed seed =
  let lvl0 = sampleLevel
      player = initialPlayer (MkCoord 4 5)
      items = [newItem 1 (Food FoodRation) (OnFloor 1 (MkCoord 7 5))]
      visible = compute lvl0.tiles lvl0.rooms player.pos
      lvl1 = { explored := visible } lvl0
      proom = find (\r => roomContains r player.pos) lvl1.rooms
      welcome = mkMessage 0 StoryMsg Welcome
  in MkGame seed (fromSeed seed) 0 0 1 0 0 False proom player [lvl1] items [] 2 2
             [] [] [welcome] Nothing visible

public export
sampleGame : Game
sampleGame = sampleGameWithSeed sampleSeed

||| The Rogue 5.4.4 `init_player()` kit, in pack order: a food ration,
||| +1 ring mail, a +1,+1 mace, a +1 short bow and 25..39 arrows
||| (`rnd(15) + 25`).  The ids start at `next`.
public export
startingKit : ItemId -> Rng -> (List Item, Rng)
startingKit next g =
  let (n, g') = uniform 15 g
      arrows : Int32
      arrows = cast n + 25
      mk : Bits32 -> ItemKind -> Int32 -> Int32 -> Int32 -> Item
      mk off k cnt ench hit =
        MkItem (next + off) k InPack cnt ench False 0 False hit
  in ([ mk 0 (Food FoodRation) 1 0 0
      , mk 1 (Armor RingMail) 1 1 0
      , mk 2 (Weapon Mace) 1 1 1
      , mk 3 (Weapon ShortBow) 1 0 1
      , mk 4 (Weapon Arrow) arrows 0 0
      ], g')

||| The player carrying the starting kit: wearing the ring mail and
||| wielding the mace.  The original sets `ISKNOW` on every piece of the
||| kit, so the weapon and armor kinds start known.
public export
equipStartingKit : List Item -> Player -> Player
equipStartingKit kit p =
  let ids = map (.id) kit
      armorId = map (.id) (find (\i => i.kind == Armor RingMail) kit)
      maceId = map (.id) (find (\i => i.kind == Weapon Mace) kit)
      (d, s) = weaponDamage Mace
  in { inventory := ids
     , worn := armorId
     , wielded := maceId
     , armor := armorValue RingMail - 1
     , weaponDice := d
     , weaponSides := s
     , weaponBonus := 1
     , weaponHitBonus := 1
     } p

startingKnown : List ItemKind
startingKnown =
  [Weapon Arrow, Weapon ShortBow, Weapon Mace, Armor RingMail]

||| A fresh run on a generated level 1.  The player starts on the up
||| stairs; descending from there uses the generated down stairs.  The
||| starting kit takes the ids after the level's items, and its arrow
||| count is rolled after the level and the appearances.
public export
newGame : Bits64 -> Game
newGame seed =
  let gen = generateLevelWithFood 1 1 1 0 (fromSeed seed)
      (appearances, rng1) = rollAppearances gen.rng
      (kit, rng') = startingKit gen.nextItemId rng1
      start = fromMaybe (MkCoord 1 1) gen.level.upStairs
      player = equipStartingKit kit (initialPlayer start)
      visible = compute gen.level.tiles gen.level.rooms start
      lvl = { explored := visible } gen.level
      proom = find (\r => roomContains r start) lvl.rooms
      welcome = mkMessage 0 StoryMsg Welcome
  in MkGame seed rng' 0 0 1 gen.noFood 0 False proom player [lvl]
             (gen.items ++ kit) (map (.id) kit)
             gen.nextMonsterId (gen.nextItemId + cast (length kit))
             startingKnown appearances
             [welcome] Nothing visible

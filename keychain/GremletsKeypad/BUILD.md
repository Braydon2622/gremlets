# Gremlets Keypad: how to build it

Your Gremlet on a tiny screen with three buttons and a knob. Turn the knob to walk it around, press the knob to feed it, and use the buttons to pet it, play, or switch Gremlets.

## Your parts

| Part | What it is |
| --- | --- |
| ESP32-S3 Reverse TFT Feather (DigiKey) | The board. The screen faces you, with 3 buttons under it: D0, D1 and D2 |
| I2C STEMMA QT Rotary Encoder breakout (Adafruit) | The knob board. The knob comes already soldered on |
| 20 mm black aluminum knob | Pushes onto the encoder shaft |
| STEMMA QT cable, 50 mm | The little 4 wire cable that connects the knob board to the Feather. No soldering |
| 3.7 V 400 mAh battery | Plugs straight into the Feather's battery port |
| A USB C cable that carries data | For loading the program and charging |

## Step 1: one tiny solder blob (5 minutes)

The board's battery meter and the knob both start at the same address (0x36), so they'd talk over each other. You fix it by closing one jumper on the knob board.

1. Flip the knob board over. Find three tiny pairs of pads marked **A0**, **A1** and **A2**.
2. Heat your iron (330°C) and tin the tip.
3. Touch the iron to **both halves of the A0 pads** at once, then touch a little solder to them. You want a small blob that connects the two halves. That's the one time a "bridge" is what you want.
4. Look closely: A0 should be joined, A1 and A2 untouched.

This changes the knob's address to 0x37. If the blob doesn't connect, reheat it and add a touch more solder.

## Step 2: put it together (5 minutes, no soldering)

1. Push the **knob** onto the encoder shaft. Line up the flat side of the shaft with the flat inside the knob.
2. Plug one end of the **STEMMA QT cable** into either port on the knob board, and the other end into the **STEMMA QT port on the Feather** (the small white 4 pin port on the edge). They only fit one way.
3. **Don't plug in the battery yet.**

## Step 3: set up Arduino (15 minutes)

You already have Arduino IDE and the ESP32 boards from the AirJelly build.

1. **Tools > Manage Libraries**, then install each of these. Click **Install All** if it asks about dependencies:
   - Adafruit ST7735 and ST7789 Library
   - Adafruit GFX Library
   - Adafruit seesaw Library
   - Adafruit MAX1704X
2. **File > Open** and choose `GremletsKeypad.ino` in this folder. Keep `sprites.h` in the same folder; it holds your Gremlets' art.
3. Plug the Feather into your Mac with USB C.
4. **Tools > Board > esp32 > Adafruit Feather ESP32-S3 Reverse TFT**.
5. **Tools > Port**, then pick the one like `/dev/cu.usbmodem...`.
6. Click **Upload** (the arrow). The first upload takes a couple of minutes.

If the upload can't connect: hold the **D0** button, tap **Reset**, let go of D0, then upload again. Press **Reset** once more when it says done.

## Step 4: turn it on

1. The screen shows **Gremlets** and then either "knob found" or "no knob".
   - **no knob:** check the cable is pushed in all the way at both ends, and that the A0 blob connects both pads.
2. Nestkeeper appears and waves.
3. Plug the battery into the Feather's battery port (the white 2 pin plug). It only fits one way. Now unplug USB and it keeps running.

## How to play

| Control | What happens |
| --- | --- |
| Turn the knob | Your Gremlet walks left or right |
| Spin the knob fast | It gets dizzy |
| Press the knob | A berry drops, and it walks over and eats it |
| D0 (left button) | Pet it: hearts |
| D1 (middle button) | Play: it dances |
| D2 (right button) | Switch to the next Gremlet (Nestkeeper, Alpocco, Beaconbit) |
| Leave it alone | It yawns and falls asleep after 45 seconds; the screen turns off after 3 minutes. Any button wakes it |

The bar at the top is how full it is. It slowly gets hungry over about 8 hours, and says "hungry" when it needs a berry. Your Gremlet and its hunger are saved when it's off.

## Charging

Plug USB C into the Feather with the battery connected. The small yellow **CHG** light is on while charging and turns off when full. The battery % shows in the top right corner.

## Tweaks

- **The knob walks the wrong way?** In `GremletsKeypad.ino`, find `onTurn(lastKnobPos - pos)` and change it to `onTurn(pos - lastKnobPos)`, then upload again.
- **More Gremlets:** ask Claude to add more species to `sprites.h` (it's made from the sheets in DesktopPets/Species).
- **Live Claude updates** (glowing when Claude needs you, like the Mac app) can come next over Wi-Fi.

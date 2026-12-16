# Double cheeseburger meal

A 3D model of a double cheeseburger on a sesame bun, served with French fries, ketchup and an iced cola on a 460 × 340 mm tray.

[Download the meal USDZ](https://github.com/katagaki/BurgerMeal/raw/refs/heads/main/Models/Meal.usdz) · [Download the diner USDZ](https://github.com/katagaki/BurgerMeal/raw/refs/heads/main/Models/Diner.usdz)

![Double cheeseburger, fries, ketchup and cola on a tray at a diner booth](Previews/diner.png)

## Studio and detail views

| Studio | Double cheeseburger |
| --- | --- |
| [![The full meal on a wooden studio table](Previews/studio.png)](Previews/studio.png) | [![Sesame bun, lettuce, pickles and two beef patties with melted cheddar](Previews/burger.png)](Previews/burger.png) |
| **French fries** | **Iced cola** |
| [![Fries in a red carton with loose fries on the tray](Previews/fries.png)](Previews/fries.png) | [![Cola with ice, condensation and a striped straw](Previews/cola.png)](Previews/cola.png) |

These views were path traced with Meal Viewer. You can also browse the [real-time previews](Previews/realtime/) or open either USDZ in Quick Look on a Mac.

## Exploded view

In Meal Viewer, double-click a part to focus on it. Press ⌘E to separate the layers and press it again to put them back together.

![Exploded double cheeseburger showing the bun, toppings, cheddar and beef patties](Previews/burger-exploded.png)

## Source files

The [Swift source](Sources/) includes the procedural models, textures, path tracer and Mac viewer. On macOS 14 or later with the Swift toolchain installed, run these commands from the repository root to regenerate the models and open the app.

```sh
./Scripts/build-app.sh
open "Build/Meal Viewer.app"
```

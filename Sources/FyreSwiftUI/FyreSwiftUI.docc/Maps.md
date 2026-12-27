# Maps

How a page shows a map, and which parts of MapKit it can use.

## Overview

The elements for maps are in a library of their own, so an app without maps does not get larger. Add `FyreMapKit` to the app, and register them before the engine starts:

```swift
let registry = FyreElementRegistry.standard()
registry.registerMaps()
```

A page then has the names and arguments of MapKit:

```xml
<Map style="frame(height: 300); mapStyle(.standard(elevation: .realistic))">
    <Marker title="Your order" systemImage="shippingbox" latitude="52.52" longitude="13.40" style="tint(.green)" />
    <MapPolyline coordinates="[[52.52, 13.40], [52.51, 13.42]]" style="stroke(.blue, lineWidth: 4)" />
</Map>
```

When the page changes a place, its marker moves. A place that is not in the world, such as `latitude="152"`, is a mistake: this one marker is missing, and the console says why.

## What Stands on a Map

| Element | Attributes |
| --- | --- |
| `<Marker>` | `latitude`, `longitude`, `title`, and `systemImage`, `image` or `monogram` for what is in the balloon |
| `<Annotation>` | `latitude`, `longitude`, `title`, `anchor`. Its children stand at the place |
| `<MapCircle>` | `latitude`, `longitude`, and `radius` in meters |
| `<MapPolyline>` | `coordinates`, a list of places, and `contourStyle="geodesic"` for the shortest way around the earth |
| `<MapPolygon>` | `coordinates` |
| `<UserAnnotation>` | `anchor` for its children. It shows where the user is, see below |

They have the modifiers of MapKit: `tint`, `foregroundStyle`, `stroke`, `strokeStyle`, `tag`, `annotationTitles`, `annotationSubtitles` and `mapOverlayLevel`.

## The Part of the World

Without anything, a map shows all that stands on it. `initialPosition` says where it begins, and with `position` the page can also move it later. Until then, the user moves it freely.

```xml
<Map position=".camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: 52.52, longitude: 13.40), distance: 900, pitch: 60))"
     style="onMapCameraChange(perform: moved)" />
```

- A position is `.automatic`, `.region(…)`, `.camera(…)`, or `.userLocation(fallback: .automatic)`, which follows the user, see below.
- `bounds` keeps the user in a part of the world, and `interactionModes="[.pan, .zoom]"` says what people can do.
- `onMapCameraChange` sends an event when the map stands still, with the `camera` and the `region` that it shows. With `frequency: .continuous`, it also comes on the way.

## What the User Chooses

With `selection`, the user can choose what has a `tag`. The page hears `change`, as from a `<List>`, and writes the tag into `selection` if it agrees:

```xml
<Map selection="shop">
    <Marker title="Shop" latitude="52.52" longitude="13.40" style="tag('shop')" />
    <Marker title="Depot" latitude="52.50" longitude="13.45" style="tag('depot')" />
</Map>
```

## Controls

`mapControls` takes them from a template: `<MapCompass>`, `<MapUserLocationButton>`, `<MapScaleView>` and `<MapPitchToggle>`, on a Mac also `<MapZoomStepper>` and `<MapPitchSlider>`, and on an Apple Watch `<MapLocationCompass>`. An Apple Watch has no `<MapScaleView>` and no `<MapPitchToggle>`.

```xml
<Map style="mapControls(content: :controls)">
    <MapCompass template="controls" />
</Map>
```

## Where the User Is

A map only shows where the user is if the app has `FyreLocation`, because the page could then find out the place: it knows what is in the middle of the map. With it, the page can also ask for the location itself, see [Capabilities and Native Functions](doc:CallsFromAPage).

Without it, `<UserAnnotation>`, `<MapUserLocationButton>` and `<MapLocationCompass>` show nothing, and `.userLocation(fallback:)` is its fallback. The console says so once for each map. If the app registers or unregisters the capability later, the maps on the screen follow.

## Large Maps

A map has at most 8,192 pixels on a side, and in all as many as an 8K screen. A larger one can end the app, which depends on the chip. If a page asks for that, its place stays as large, the map in the middle of it gets what it can have, and the console says so. Each marker takes time, too: 1000 of them take about two seconds on a Mac, also in Swift.

## What Is Not There

A page cannot write what needs code: `MapReader`, and the places that Apple Maps knows, such as `mapItemDetailSheet` and `<LookAroundPreview>`.

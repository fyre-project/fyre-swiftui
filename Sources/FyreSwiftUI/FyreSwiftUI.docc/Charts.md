# Charts

How a page shows a chart, and which parts of Swift Charts it can use.

## Overview

The elements for charts are in a library of their own, so an app without charts does not get larger. Add `FyreCharts` to the app, and register them before the engine starts:

```swift
let registry = FyreElementRegistry.standard()
registry.registerCharts()
```

A page then has the marks, axes and modifiers of Swift Charts, with their own names and arguments:

```xml
<Chart style="chartYAxisLabel('Orders'); frame(height: 240)">
    <BarMark x='.value("Day", "Monday")' y='.value("Orders", 12)' style="foregroundStyle(.blue)" />
    <BarMark x='.value("Day", "Tuesday")' y='.value("Orders", 19)' style="cornerRadius(4)" />
    <RuleMark y='.value("Goal", 15)' />
</Chart>
```

When the page changes a value, its bar grows or shrinks. If something is wrong with one mark, only this one is missing, and the console says why.

## The Values of a Mark

A value has a name, which VoiceOver reads, and what the chart shows:

| Value | What it is |
| --- | --- |
| `.value("Day", "Monday")` | A text |
| `.value("Orders", 12)` | A number. As in Swift, `12` is a whole number and `12.5` is not, and the axis of whole numbers has only whole ones. In a chart with both, version 26 goes by the first number of the axis |
| `.value("Hours", 8..<17)` | Everything between two numbers |
| `.value("Day", "2026-12-26", unit: .day)` | A whole day, or with another `unit` an hour, a month and so on |
| `.value("Time", Date("2026-12-26T18:30", strategy: .iso8601))` | A moment |

Without a `unit` and without `Date`, a date is a text like any other. Give all marks of a chart the same type on an axis.

## Marks

| Element | Attributes |
| --- | --- |
| `<BarMark>`, `<RectangleMark>` | `x` and `y`. Instead of one of them, there can be a start and an end, such as `yStart` and `yEnd`: two values, or two numbers of points. `width` and `height` are `.automatic`, a number of points, `.ratio(0.5)` or `.inset(4)`. A bar also has `stacking` |
| `<LineMark>` | `x`, `y`, and `series` if there are several lines |
| `<AreaMark>` | `x` and `y`, one of them also as a start and an end, `series` and `stacking` |
| `<PointMark>` | `x` and `y`. One of them can be a number of points |
| `<RuleMark>` | `x` or `y`, and for the other one a start and an end if the line does not go through the whole chart |
| `<SectorMark>` | `angle`, `innerRadius`, `outerRadius`, `angularInset` |
| `<Plot>` | None. It puts marks together, so that they can have one style |

`stacking` is `standard`, `normalized`, `center` or `unstacked`. A mark takes the modifiers of Swift Charts, for example `foregroundStyle(by: .value("City", "Berlin"))`, `symbol(.diamond)`, `interpolationMethod(.catmullRom)` or `annotation(position: .top, content: :note)`. It is no view, so `:hover` does nothing on it.

## Axes

`chartXAxis` and `chartYAxis` take `.hidden`, or the parts of the axis from a template:

```xml
<Chart style="chartYAxis(content: :sales)">
    <BarMark x='.value("Day", "Monday")' y='.value("Sales", 1200)' />
    <AxisMarks template="sales" position="leading" values="[0, 500, 1000, 1500]">
        <AxisGridLine />
        <AxisValueLabel format=".currency(code: 'EUR')" />
    </AxisMarks>
</Chart>
```

- `values` is a list, `.automatic(desiredCount: 5)`, `.stride(by: 10)`, or for dates `.stride(by: .month)`.
- Inside, `<AxisGridLine>`, `<AxisTick>` and `<AxisValueLabel>` say what each value gets. Without anything inside, it gets all three.
- `format` is `.number`, `.percent`, `.currency(code: "EUR")` or `.dateTime`, and more can follow, as in `.number.precision(.fractionLength(1))` and `.dateTime.day().month(.wide)`.
- An `<AxisValueLabel>` can also have views inside. They are the same for each value.

## Scales

A scale says which values an axis covers, and which color a value gets:

```xml
<Chart style='chartYScale(domain: 0...100); chartForegroundStyleScale(domain: ["Berlin", "Paris"], range: [.blue, .orange])'>
    <LineMark x='.value("Week", 1)' y='.value("Sold", 40)' style='foregroundStyle(by: .value("City", "Berlin"))' />
    <LineMark x='.value("Week", 2)' y='.value("Sold", 70)' style='foregroundStyle(by: .value("City", "Berlin"))' />
</Chart>
```

There are `chartXScale`, `chartYScale`, `chartForegroundStyleScale`, `chartSymbolScale`, `chartSymbolSizeScale` and `chartLineStyleScale`. A color for each value stands in `domain` and `range`, in the same order.

## What the User Chooses

An attribute of the `<Chart>` says what is chosen. When the user touches the chart, the page hears `change` with the new value, and writes it into the attribute if it agrees:

```xml
<Chart day="Monday" style="chartXSelection(value: attr(day))">
    <BarMark x='.value("Day", "Monday")' y='.value("Orders", 12)' />
    <BarMark x='.value("Day", "Tuesday")' y='.value("Orders", 19)' />
</Chart>
```

- `chartXSelection`, `chartYSelection` and `chartAngleSelection` do that. The first two also have `range`, whose value is a list with the first and the last one, such as `["Monday", "Friday"]`. No automatic test chooses a range yet, so try that by hand before you count on it.
- With `chartScrollableAxes(.horizontal)` and `chartXVisibleDomain(length: 7)`, the user can scroll. `chartScrollPosition(x: attr(day))` works the same way, but the chart does not wait for the page. `chartScrollPosition(initialX: 20)` only says where it begins.

## Many Marks

When one mark changes, the chart makes all its marks anew, and so does Swift Charts. With 1000 marks, that takes about 50 ms on a Mac, and 20 ms for the same chart in Swift. A hundred changes at once take no longer than one. So let a script change all marks in one go, and not one after the other, and show only as many as people can tell apart.

## What a Chart Refuses

Swift Charts ends the app over some values, for example a logarithmic scale for a chart with a 0 in it. A page must not do that to your app, so `FyreCharts` looks at the values first. If a scale, an axis or a scroll view cannot show them, the chart stays without it, and the console says why. An axis has 1000 values at most, and a chart that scrolls is 200 times as long as its visible part at most.

## What Is Not There

A page cannot write what needs code: `ChartProxy`, a chart of a function, and what a `mapping` works out. For a whole set of data at once, such as a `BarPlot`, write the marks themselves.

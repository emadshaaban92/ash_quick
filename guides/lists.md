# Lists

A list page reads through the resource's lookup action (see the
[Resources guide](resources.md)), or the QuickView's
`list: [default_action: ...]`. Its search, sort, filter and page are carried
in the URL, so a link opens the list as it was, and the export follows its
search, sort and filter.

## Page size and counting

A list page opens at the action's `default_limit` and reads at most its
`max_page_size` rows (Ash's default is 250), whatever `?limit=` asks for. A
"Rows per page" select in the footer offers the default, then each of 10, 25,
50, 100 and 250 that is at least twice the default and within
`max_page_size`, and writes `?limit=`. It is left out when no pick would
change the page: the default is the only size, or every row fits on the
smallest one.

The list asks for a total on every read, so its footer reads "Showing 1-20 of
340" and its pager links to the last page, unless the action says
`countable false`. That is the knob for a table too big to count: the footer
reads "Showing 1-20" with no total, and the pager steps to the previous and
next page, offering the next only while there are more rows.

## Sorting

A visitor sorts a list by clicking a column's header: ascending, then
descending, then back to the list's default order. The column goes first, and
the QuickView's `sort_by` and the action's own sort still order the rows it
ties on. One column at a time, carried in the URL as `?sort=name` or
`?sort=-owner.name`.

Every list column Ash can sort in the data layer is sortable unless the
QuickView says otherwise: public attributes, aggregates and expression
calculations, of the resource or reached through public to-one relationships.
Calculations Ash computes in Elixir are not, nor is a `sensitive?` field, whose
masked value the order of the rows would give away; a field or relationship
with `sortable? false` opts out. Sorting by an unindexed column reads the whole
table, which is nothing on a small one; for a large one, name the columns it
has indexes for:

```elixir
use AshQuick.LiveView.QuickView,
  resource: MyApp.Sales.Order,
  list: [
    fields: [:number, :placed_at, :total, [customer: :name]],
    sortable: [:number, :placed_at, [customer: :name]]
  ]
```

`sortable: []` turns sorting off. Each entry has to be one of the list's
fields that Ash can sort; the QuickView refuses any other when it compiles. A
`?sort=` naming any other column is dropped, and the list reads in its default
order. The sort goes through `Ash.Query.sort_input/3`, so field policies apply
to it as they do to a filter.

## Filtering

A list's filter button opens a form that builds a filter row by row: a field,
an operator and a value, in groups joined by AND or OR. The applied filter is
carried in the URL and shown above the list as chips.

The form offers every public, `filterable?` attribute, aggregate and
calculation of a type it has a row for: strings, numbers, dates, timestamps,
booleans, UUIDs, atoms, amounts of money, fields with a fixed set of values,
and lists of such values (`{:array, :atom}` with `one_of` on its items, or a
list of an `Ash.Type.Enum`). It leaves out:

- a `sensitive?` field, which a filter would give back a character at a time
  ("starts with 4", then "43");
- a belongs_to relationship's source attribute;
- a field Ash filters by simple equality only
  (`filterable? :simple_equality`);
- a calculation with no `expression/2`, which a filter cannot ask in SQL;
- any field a field policy hides from the visitor on every record.

A visitor left with no field to filter by sees no filter button.

An AshMoney `:money` field, stored as its default `money_with_currency`, is
compared by its amount, with one in the same currency: `EUR 10` is in euros,
and `10` in the field's default currency, as its form input reads it, or with
none set, in the currency of Localize's locale. The form holds each row with
its currency, `USD 10`, so a link reads the same for every reader. A row in
another currency never matches, except under `!=`.

A list is filtered with Has Any Of, which keeps the rows whose list holds any
of the values picked. Is Empty is offered on every list, `allow_nil?: false`
or not, and counts one holding nothing as empty, as it counts a blank string
on a string field.

A link can carry a filter written by hand. The list reads only what the form
could have written: rows on the fields the form offers, by its operators, each
with one value or, for Any Of and Has Any Of, a list of them, joined by AND or
OR. It drops any other row before it reads, and tells the visitor the filter
couldn't be applied.

### Choosing the fields

Filtering by an unindexed column reads the whole table. For a large one, name
the fields it has indexes for, in the order the form lists them:

```elixir
use AshQuick.LiveView.QuickView,
  resource: MyApp.Sales.Order,
  list: [
    fields: [:number, :placed_at, :total, [customer: :name]],
    filterable: [:number, :placed_at, :status]
  ]
```

A field need not be a list column to be filterable, and field policies still
narrow the list for each visitor. `filterable: []` leaves the filter button
out. Each entry has to be a field the form offers; the QuickView refuses any
other when it compiles.

To add to the fields the form offers by default, rather than replace them,
name `:defaults` among them. It stands for those fields, in their order, read
off the resource, so an attribute it gains later is offered too:

```elixir
list: [
  fields: [:sku, :name, [brand: :name]],
  filterable: [:defaults, brand: :name]
]
```

It can go anywhere in the list, and a field named before it comes first and
is not offered twice. A field named `defaults` is offered only through it.

### A related record's field

`filterable:` also reaches one hop through a public belongs_to, to a field the
form would offer on the related resource:

```elixir
list: [
  fields: [:sku, :name, [brand: :name]],
  filterable: [:sku, :name, brand: :name, brand: :code]
]
```

The form lists such a field as "Brand › Name", draws its value as the brand's
field is drawn, and the URL names its rows `brand.name`. A row asks whether
the product's brand matches, as `exists(brand, ...)`, inside which Ash applies
the brand's read policies, so a product is never kept for a brand its reader
may not read; the brand's field policies narrow the fields offered, as the
list's own do. Both are asked as a read through the relationship, so a policy
written with `accessing_from(Product, :brand)` holds as it does for the brand
column. A brand whose read policy refuses the reader outright offers them none
of its fields; one that only filters which brands they read stays offered.

Is Empty on such a field keeps a product with no brand, when the relationship
allows none, and one whose brand its reader may not read: the column shows
both blank. A list without `filterable:` offers no related field. Index the
relationship's source attribute and the related field on a large table. A
field through a to-many relationship, or a longer path, is refused when the
QuickView compiles.

### Related records themselves

A relationship named alone in `filterable:` filters by the related records
themselves rather than by one of their fields, so renaming a brand never
empties a filter on it, and two brands sharing a name are told apart:

```elixir
list: [
  filterable: [:sku, :brand, :tags, tags: :group]
]
```

`:brand` is a belongs_to, `:tags` a has_many or many_to_many, and
`tags: :group` a belongs_to of the tags' destination, reached through them: two
hops at most, the second a belongs_to. The row is Any Of, its records picked
in a searchable picker through the destination's lookup action, and Is Empty /
Is Not Empty where the relationship can hold none. It keeps a product whose
relationship holds any record picked, asked as `exists(tags, id in ^ids)`, so
the destination's read policies apply. The URL holds the picked primary keys,
and its chip names them, read with the visitor's scope: one they may not read
is shown as "Unavailable record", never by its name. The destination must be
an AshQuick resource with one primary key and a lookup action, and a visitor
who may not read it directly is offered no such row, since its picker could
find nothing.

### Filtering by a cell

A cell whose column shows a field the filter offers its reader has a small
menu of its own, behind a funnel button that shows while the pointer is over
the cell, or once the cell is tapped or focused. It filters the list by the
cell's value, or filters that value out, beside the filter already applied:
under an AND root the row is added, and an OR root goes into a group beside
it, so the list only narrows. The row names exactly the field the column
shows, `brand.name` for a `[brand: :name]` column, so a related column offers
it only when `filterable:` names that field.

What a cell offers depends on what it holds: `=` and `!=` on a value,
Is Empty and Is Not Empty on an empty cell, Has Any Of each item of a list of
fixed-set values, On Day of a timestamp in the reader's zone, and on a stored
map, `=` at each of its first keys, and at the keys of a small map one
level down. A float, a `sensitive?` field and one field policies hide offer
nothing, and on a field a field policy hides on some of the reader's rows, an
empty cell offers nothing either, as the list refuses Is Empty there.

Filtering a value out also leaves out the rows where the field is empty: `!=`
compares with the value, and an empty field holds none to compare, as
SQL's `!=` never matches `NULL`. To keep them too, put the row in an OR group
beside an Is Empty row.

## Predefined filters

A QuickView's `:filters` option draws toggle buttons above the list, each an
expression of the page's own. See `AshQuick.LiveView.QuickView`.

# Lists

A list page reads through the resource's lookup action (see the
[Resources guide](resources.md)), or through the action the QuickView names
in `list: [default_action: ...]`.

The search, sort, filter and page are all kept in the URL, so a link opens
the list in the same state. The export uses the same search, sort and
filter.

An export reads the list in batches, by keyset when the action has keyset
pagination. Without `config :ash, :keyset_signing_secret`, Ash cannot build a
keyset from some types, such as `Money`. An export sorted by one of them then
reads by offset, which can repeat or skip a row that changes while it runs. Set
the secret to keep it on keysets.

## Page size and counting

A list opens with the action's `default_limit` rows per page. It never reads
more than the action's `max_page_size` (250 by default in Ash), whatever
`?limit=` asks for.

A "Rows per page" select in the footer writes `?limit=`. It offers the
default size, and then each of 10, 25, 50, 100 and 250 that is at least
twice the default and no more than `max_page_size`. The select is hidden
when no choice would change the page.

The list asks for a total on every read, so the footer says "Showing 1-20
of 340" and the pager links to the last page. For a table that is too big
to count, set `countable false` on the action. The footer then says
"Showing 1-20", and the pager only has previous and next.

## From a row to the next record

A row's "View details" link carries the list's search, sort, filter and
page. The details page draws a previous and a next arrow in its header,
with the record's place between them: "21 of 45". They step through the
list in its order and stay inside its filter. The count is the list's
total, so an action with `countable false` gets the arrows alone.

The arrows work from the page of rows the list held, and read the list
again only to cross to the page before or after. "Back to list" opens the
page the visitor has reached. The rows are not updated while a details
page is open. A details page opened with no list before it, by a reload or
a link from another page, shows no arrows.

A custom details template places the arrows with
`AshQuick.Components.neighbour_nav/1`. An event of your own can open the
next record with `AshQuick.LiveView.Neighbours.neighbour_path/3`. See
`AshQuick.LiveView.Neighbours`.

## Sorting

Click a column header to sort by it. The first click sorts ascending, the
second descending, and the third goes back to the list's default order.

You sort by one column at a time. The URL holds it as `?sort=name` or
`?sort=-owner.name`. The QuickView's `sort_by` and the action's own sort
still apply after it, to order rows with the same value.

By default, a list column is sortable when Ash can sort it in the data
layer. That covers public attributes, aggregates and expression
calculations, on the resource itself or through public to-one
relationships. These are not sortable:

- a calculation that Ash computes in Elixir;
- a `sensitive?` field, because the row order would reveal its hidden
  value;
- a field or relationship with `sortable? false`.

Sorting by a column with no index reads the whole table. That is fine for a
small table. For a large one, name the columns that have an index:

```elixir
use AshQuick.LiveView.QuickView,
  resource: MyApp.Sales.Order,
  list: [
    fields: [:number, :placed_at, :total, [customer: :name]],
    sortable: [:number, :placed_at, [customer: :name]]
  ]
```

`sortable: []` turns sorting off. Each entry must be one of the list's
fields, and one that Ash can sort. Any other entry is a compile error.

A `?sort=` that names any other column is ignored, and the list uses its
default order. The sort goes through `Ash.Query.sort_input/3`, so field
policies apply to it as they do to a filter.

## Filtering

The filter button opens a form. You build the filter one row at a time: a
field, an operator and a value. Rows are put in groups joined by AND or OR.
The applied filter is kept in the URL and shown above the list as chips.

### Which fields are offered

The form offers every public, `filterable?` attribute, aggregate and
calculation whose type it supports:

- strings, numbers, dates, timestamps, booleans, UUIDs and atoms;
- amounts of money;
- fields with a fixed set of values;
- lists of such values: `{:array, :atom}` with `one_of` on its items, or a
  list of an `Ash.Type.Enum`.

It leaves out:

- a `sensitive?` field, because filters could be used to guess its value
  one character at a time ("starts with 4", then "starts with 43");
- the source attribute of a belongs_to relationship;
- a field that Ash filters by simple equality only
  (`filterable? :simple_equality`);
- a calculation with no `expression/2`, because it cannot be filtered in
  SQL;
- a field that a field policy hides from the visitor on every record.

A visitor with no field to filter by sees no filter button.

### Money

An AshMoney `:money` field, stored as the default `money_with_currency`
type, is compared by amount with a value in the same currency. `EUR 10`
means ten euros. A plain `10` uses the field's default currency, or the
currency of Localize's locale when the field has none. A row in another
currency never matches, except with `!=`.

### Fixed sets of values

A field with a fixed set of values, such as an enum, is also filtered with
Any Of and None Of. You pick the values in a picker, by their labels. Any
Of keeps the rows that hold one of them, and None Of the rows that hold
another value. Like `!=`, None Of leaves out the rows where the field is
empty.

### Lists of values

A field that holds a list is filtered with Has Any Of, which keeps the rows
whose list holds at least one of the picked values. Is Empty matches an
empty list, just as it matches a blank string on a string field.

### Filters in links

A link can carry a filter written by hand. The list only accepts rows the
form itself could have written. Any other row is dropped, and the visitor
is told that the filter could not be applied.

### The filter form on a page of your own

`AshQuick.LiveView.Components.FilterForm` is the form by itself, for a page
that keeps a filter under a name or chooses the rows of a report. It hands
your page the applied filter as the text a list keeps in its link:

```heex
<.live_component
  module={AshQuick.LiveView.Components.FilterForm}
  id="order-filter"
  resource={MyApp.Shop.Order}
  scope={@scope}
  filter={@filter}
  on_apply={&send(self(), {:filter_applied, &1})}
/>
```

A list opens with that filter when the text is its `custom_filter`
parameter, so a kept filter is a link to the list. The list checks it as it
checks any link. The form checks the filter it opens with in the same way:
a row on a field it does not offer this visitor is left out, and the form
says so.

The form never hands `on_apply` a row with no value. It leaves such rows
out of the text, and they stay in the form. A filter written by hand, in a
link or in your own code, can hold one. The form opens it as a row to
finish.

### Using a kept filter

`AshQuick.FilterText` is for the page that keeps that text. Store the text
as it is, and do not read inside it.

`query/4` filters an `Ash.Query` by the text, for one reader:

```elixir
case AshQuick.FilterText.query(MyApp.Shop.Order, folder.filter, scope,
       filterable: [:number, :status, :total]
     ) do
  {:ok, query} -> Ash.read(query, scope: scope)
  {:dropped, _query} -> {:error, :filter_rows_left_out}
  {:error, reason} -> {:error, reason}
end
```

It checks the text as a list checks a link. A row is used only when its
field is in `filterable`, and when no field policy hides that field from
the reader in `scope`. A row with no value yet, such as Status equals
nothing, filters by nothing and is left out too.

`{:dropped, query}` means some rows were left out, for either reason, and
the query holds the rest. When no row is left, the query is not narrowed at
all, so decide what your page shows then. `{:ok, query}` means every row of
the text is in the query. On Day reads its day in the time zone of `scope`.

The other functions cover the rest of what a page does with the text:

- `list_path/2` is the link to a list page that opens with the filter.
- `all/1` joins several filters with "and", for a folder inside a folder.
- `narrow/4` adds one row, such as `narrow(text, :status, :equals, :open)`.
  It raises for a value that filters by nothing, such as `""`.
- `summary/1` is a function component. It says what the filter does, as the
  list's chips do. It leaves out the rows `query/4` leaves out, and adds a
  note when there are any.

```heex
<AshQuick.FilterText.summary
  filter={@folder.filter}
  resource={MyApp.Shop.Order}
  scope={@scope}
/>
<.link navigate={AshQuick.FilterText.list_path(~p"/orders", @folder.filter)}>
  Open the list
</.link>
```

### Choosing the fields

Filtering by a column with no index reads the whole table. For a large
table, name the fields that have an index. The form lists them in the order
you give:

```elixir
use AshQuick.LiveView.QuickView,
  resource: MyApp.Sales.Order,
  list: [
    fields: [:number, :placed_at, :total, [customer: :name]],
    filterable: [:number, :placed_at, :status]
  ]
```

- A field does not need to be a list column to be filterable.
- Field policies still reduce the fields for each visitor.
- `filterable: []` removes the filter button.
- Each entry must be a field the form can offer. Any other entry is a
  compile error.

To add fields to the default ones instead of replacing them, include
`:defaults`. It stands for the default fields, in their default order. They
are read from the resource, so an attribute added later is offered too:

```elixir
list: [
  fields: [:sku, :name, [brand: :name]],
  filterable: [:defaults, brand: :name]
]
```

`:defaults` can go anywhere in the list. A field you name before it comes
first and is not offered twice.

### A related record's field

`filterable:` can also name a field of a related record, one step away
through a public belongs_to. The field must be one the form would offer on
the related resource:

```elixir
list: [
  fields: [:sku, :name, [brand: :name]],
  filterable: [:sku, :name, brand: :name, brand: :code]
]
```

The form shows such a field as "Brand › Name", and the URL names its rows
`brand.name`.

A row runs as `exists(brand, ...)`, so Ash applies the brand's read
policies: a product never matches through a brand its reader may not read.
The brand's field policies reduce the fields offered. Both are checked as a
read through the relationship, so a policy written with
`accessing_from(Product, :brand)` applies. A reader whose access to brands
is forbidden completely is offered none of the brand's fields. A policy
that only filters which brands the reader sees keeps the fields on offer.

Is Empty on such a field matches a product with no brand, and a product
whose brand the reader may not read. The column is blank in both cases.

A list without `filterable:` offers no related fields. A field through a
to-many relationship, or through more than one relationship, is a compile
error. On a large table, index the relationship's source attribute and the
related field.

### Related records themselves

Name a relationship alone in `filterable:` to filter by the related records
themselves, not by one of their fields. The filter then holds the records'
primary keys. Renaming a brand does not break it, and two brands with the
same name stay separate:

```elixir
list: [
  filterable: [:sku, :brand, :tags, tags: :group]
]
```

Here `:brand` is a belongs_to, and `:tags` is a has_many or many_to_many.
`tags: :group` is a belongs_to on the tags' resource, reached through the
tags. That is the limit: two steps at most, and the second must be a
belongs_to.

- Any Of and None Of are offered on every record row. You pick the
  records in a searchable picker, which reads through the related
  resource's lookup action. Is Empty and Is Not Empty are offered when
  the relationship can be empty.
- `=` and `!=` pick one record, as in "Brand = Acme". They are offered
  when every step is a belongs_to, as for `:brand`. `:tags` and
  `tags: :group` go through a to-many relationship, so they offer Any Of
  and None Of only. `=` filters as Any Of with that one record, and
  `!=` as None Of with it. A new row on such a relationship starts on `=`.
- Any Of runs as `exists(tags, id in ^ids)`, so the related resource's
  read policies apply. None Of runs as `not exists(tags, id in ^ids)`. It
  keeps a record that holds none of the picked records, and so also one
  with no related record at all.
- None Of and `!=` never match by a record the visitor may not read. For
  that visitor no row holds it, so every row is kept.
- The chip shows the records' names, read with the visitor's scope. A
  record the visitor may not read is shown as "Unavailable record".
- The related resource must be an AshQuick resource with a single primary
  key and a lookup action. A visitor who may not read it is not offered
  the row.

### Filtering by a cell

A cell has a small filter menu when its column shows a field the filter
form offers to the reader. The menu is behind a funnel button, which shows
when the pointer is over the cell, or when the cell is tapped or focused.

The menu filters the list by the cell's value, or filters that value out.
The new row is combined with the filter already applied, so the list only
gets narrower.

The row names the same field the column shows: `brand.name` for a
`[brand: :name]` column, and `brand` for a `:brand` column, which shows the
related record itself. So a related column only has the menu when
`filterable:` names that same field, or that same relationship alone.

A `:brand` or `:tags` column adds the row the form's picker adds: the
related record's primary key, compared by `=` or `!=`, or for `:tags` each
record's, compared by Any Of. Its entries name each record by its display
label, as the picker does. The chip, the filter link and the read treat
the row as the form's own.

| Cell | Offers |
|---|---|
| a value | `=` and `!=` |
| empty | Is Empty and Is Not Empty |
| a list of fixed-set values | Has Any Of, for each item |
| a timestamp | On Day, in the reader's timezone |
| a stored map | `=` for each top-level key, and for the keys of a small map one level down |
| a related record, through a belongs_to | `=` and `!=` that record |
| related records, through a has_many or many_to_many | Any Of, for each record |
| no related record | Is Empty and Is Not Empty, where the form offers them |

A float, a `sensitive?` field and a field hidden by field policies offer
nothing. Neither does a relationship whose records the reader may not
read, nor one through two relationships, such as `tags: :group`. When a
field policy hides the field on only some of the reader's rows, an empty
cell offers nothing either, because the list refuses Is Empty there.

Filtering a value out with `!=` also leaves out the rows where the field is
empty, as in SQL. To keep those rows, put the row in an OR group with an
Is Empty row.

## Predefined filters

A QuickView's `:filters` option adds filters you write to the list's Filter
menu, each with a checkbox. Each one applies an expression. See
`AshQuick.LiveView.QuickView`.

A ticked filter is kept in the URL, in `selected_filters`, and shown above
the list as a chip with its label. The chip's ✕ unticks it. "Clear all"
removes every chip.

## Saved filters

A reader can keep a filter under a name and tick it again later. Saved
filters are kept in an Ash resource in your app, the store. The installer
generates one, and so does this task:

```console
$ mix ash_quick.gen.saved_filters
```

Check that it wrote a migration for the `saved_filters` table, and run
it. When `mix ash.codegen` finds nothing to change, the store's domain is
missing from your app's `ash_domains`.

Name the store in config:

```elixir
config :ash_quick, saved_filter_resource: MyApp.SavedFilters.SavedFilter
```

With no store configured, no list shows a saved filter or a way to save
one. `AshQuick.SavedFilter.Store` lists what a store must have.

On a list:

- Once a custom filter is applied, "Save this filter" shows beside its
  chips above the list. It asks for a name and saves a new filter. The
  saved filter is then ticked in place of the custom one. When the store
  refuses the name because the reader already has one like it, the list
  says so.
- Only the custom filter is saved. So "Save this filter" does not show
  while a predefined or saved filter is ticked beside it.
- A saved filter sits in the Filter menu beside the predefined ones, with a
  checkbox. The menu shows even when the list has no predefined filter.
- A ticked saved filter narrows the list together with everything else that
  is applied. It does not change the rows of the filter form.
- It shows as one chip with its name. The chip's ✕ unticks it. Hover the
  chip to read what it filters by.
- The URL names it by its id, in `selected_filters`, so a link to the list
  keeps it. A reader who may not read that saved filter gets a message, and
  the list without it.
- Rename and Delete sit beside it in the menu, each only when the store's
  policies allow it for this reader. A saved filter's rows do not change:
  to change them, save a new filter and delete the old one.
- The menu holds up to 100 saved filters. The reader's own come first, by
  name: a filter counts as theirs when its `owner_id` is the actor's `id`.
  Filters other people saved follow, by name, when the store lets the
  reader read them. A reader who saved 100 filters and may delete them
  cannot save another until one is deleted.

A saved filter belongs to a resource, not to a page. Every list over the
same resource offers it. A list's `filterable:` option does not limit a
saved filter: it is applied whole, as a predefined filter is.

It is also refused whole. When one of its rows is on a field this reader
may not filter by, such as a `sensitive?` field or one that field policies
hide, the list ignores the saved filter and says so. No part of it is
applied.

AshQuick reads and writes the store with the reader's scope, so the store's
policies decide who sees and changes a saved filter. The generated store
lets a person read, change and delete only what they saved. To share
filters, see "Sharing filters" in `AshQuick.SavedFilter.Store`. To show a
page only the filters saved on it, see "One list of filters per page"
there.

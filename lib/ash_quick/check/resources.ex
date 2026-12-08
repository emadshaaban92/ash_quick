defmodule AshQuick.Check.Resources do
  @moduledoc false
  # Two checks a resource-level verifier cannot make, because it only sees one
  # resource: a resource without the extension, and two resources with the same
  # liveness prefix.

  alias AshQuick.Check.Finding
  alias AshQuick.Topics

  def run([]), do: {[], [{:resources, "no domains were given, so no resource was read"}]}

  def run(domains) do
    resources =
      domains
      |> Enum.flat_map(&Ash.Domain.Info.resources/1)
      |> Enum.uniq()
      |> Enum.reject(&Ash.Resource.Info.embedded?/1)

    {missing_extension(resources) ++ colliding_prefixes(resources), []}
  end

  # Advisory only. Embedded resources are dropped above: they have no page.
  # The store of saved filters is generated without the extension, so a host
  # is not advised about a file AshQuick wrote for it.
  defp missing_extension(resources) do
    for resource <- resources,
        resource != AshQuick.Config.saved_filter_resource(),
        AshQuick not in Spark.extensions(resource) do
      %Finding{
        check: :missing_extension,
        subject: resource,
        severity: :advisory,
        message: """
        #{inspect(resource)} does not carry the AshQuick extension.

        Nothing here is broken — but nothing checks it either: it has no \
        declared label, no optimistic lock and no audit trail, and no verifier \
        runs over a resource that never took the extension on. A resource \
        nothing will ever render is a fine place to leave it.

            use Ash.Resource,
              extensions: [AshQuick]
        """
      }
    end
  end

  # Two resources publishing on one topic refresh each other's pages. Only
  # resources that publish are compared.
  defp colliding_prefixes(resources) do
    resources
    |> Enum.filter(&Topics.enabled?/1)
    |> Enum.group_by(&Topics.prefix/1)
    |> Enum.filter(fn {_prefix, sharing} -> length(sharing) > 1 end)
    |> Enum.sort()
    |> Enum.map(fn {prefix, sharing} -> collision(prefix, sharing) end)
  end

  defp collision(prefix, sharing) do
    %Finding{
      check: :colliding_liveness_prefix,
      subject: prefix,
      message: """
      #{Enum.map_join(sharing, " and ", &inspect/1)} all publish on \
      "#{prefix}".

      A QuickView subscribes to its resource's prefix, so each of these \
      resources' writes reach every one of the others' pages: a list refetches \
      over a record it does not hold, and a details view reloads for a change \
      to something else. Nothing raises, and the page that behaves oddly is \
      not the page anyone edited.

      The prefix defaults to the resource's `short_name`, so a collision means \
      two resources share one — or one of them declared the other's:

          ash_quick do
            liveness do
              prefix "catalog_products"
            end
          end
      """
    }
  end
end

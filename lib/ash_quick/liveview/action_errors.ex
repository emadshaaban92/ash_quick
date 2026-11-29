defmodule AshQuick.LiveView.ActionErrors do
  @moduledoc false
  # Turns Ash action errors into messages for the user.
  #
  # `user_facing_message/1` is the one entry point. Expected failures
  # (validation, lock conflicts, authorization) keep their text. Anything
  # unexpected is reported to Tower and replaced with a generic sentence, so
  # internal structs never reach the user.

  # AshQuick's own sentences are translated through its own catalogue.
  use Gettext, backend: AshQuick.Gettext

  alias AshQuick.Labels

  @doc "A friendly message for an optimistic-lock (`StaleRecord`) conflict."
  def stale_message,
    do:
      gettext(
        "This record changed since you opened it — reload to see the latest, then try again."
      )

  @doc "A friendly message for an authorization (`Forbidden`) failure."
  def forbidden_message, do: gettext("You don't have permission to do that.")

  @doc """
  The message for the authorization failure `error` describes: the
  `error_message` of the policy that refused it, when that policy has one, else
  `forbidden_message/0`.

  The policy's message is a msgid like Ash's own, so it goes through
  `translate/2`. Only that message is read, never the rest of the policy error:
  its breakdown describes the host's policies, and is not for the person
  refused. An `error_message` function that returns an exception of its own
  replaces the policy error, so it has no message here and the fixed sentence is
  shown.
  """
  def forbidden_message(error), do: policy_message(error) || forbidden_message()

  @doc """
  The `error_message` of the policy that raised the authorization failure
  `error`, translated, or `nil` when that policy has none.

  It is how a refusal is worded wherever one is shown: a flash after a run,
  and the forbidden panel in place of a form.
  """
  def policy_message(error) do
    case policy_messages(error) do
      [message | _] -> translate(message, [])
      [] -> nil
    end
  end

  # A policy's `error_message` arrives as `custom_message` on the
  # `Forbidden.Policy`. Only a string message is shown.
  defp policy_messages(error) do
    error
    |> List.wrap()
    |> Enum.flat_map(fn
      %Ash.Error.Forbidden.Policy{custom_message: message}
      when is_binary(message) and message != "" ->
        [message]

      %{errors: errors} when is_list(errors) ->
        policy_messages(errors)

      _other ->
        []
    end)
  end

  @doc "A friendly message for a record that isn't there."
  def not_found_message,
    do:
      gettext(
        "That record no longer exists — it may have been deleted since you opened this page."
      )

  @doc "A friendly, non-leaking message for an unexpected failure."
  def generic_message,
    do:
      gettext(
        "Something went wrong on our end. Please try again, or contact support if it keeps happening."
      )

  @doc """
  Whether `error` (or any error it wraps) is an `Ash.Error.Changes.StaleRecord` —
  the optimistic-lock conflict raised when the record changed since it was loaded.
  """
  def stale_record?(error), do: wraps_error?(error, Ash.Error.Changes.StaleRecord)

  @doc """
  Whether `error` is (or wraps) an `Ash.Error.Forbidden` — an authorization
  failure raised when the actor is not allowed to run the action.
  """
  def forbidden?(error), do: wraps_error?(error, Ash.Error.Forbidden)

  @doc """
  Whether `error` is (or wraps) an `Ash.Error.Query.NotFound` — the record the
  action was aimed at isn't there.
  """
  def not_found?(error), do: wraps_error?(error, Ash.Error.Query.NotFound)

  # Never raises, whatever the term, so an unexpected `{:error, term}` goes to
  # the generic path.
  defp wraps_error?(error, module) do
    error
    |> List.wrap()
    |> Enum.any?(fn
      %{errors: errors} = err when is_list(errors) ->
        is_struct(err, module) or Enum.any?(errors, &is_struct(&1, module))

      other ->
        is_struct(other, module)
    end)
  end

  @doc """
  Turns any action error into a safe, human-readable message suitable for a
  flash or an error banner.

  - already-human strings pass through untouched;
  - stale-record conflicts and missing records get their friendly copy;
  - authorization failures say the refusing policy's `error_message`, or the
    friendly copy when it has none;
  - `Ash.Error.Invalid` is rendered from its sub-errors, one sentence per thing
    that was wrong with the input;
  - everything else is reported to Tower and reduced to `generic_message/0`.

  A field is named as `resource`, the action's, labels it (`AshQuick.Labels`).
  """
  def user_facing_message(error, resource \\ nil)

  def user_facing_message(message, _resource) when is_binary(message), do: message

  def user_facing_message(error, resource) do
    cond do
      stale_record?(error) -> stale_message()
      forbidden?(error) -> forbidden_message(error)
      match?(%Ash.Error.Invalid{}, error) -> invalid_message(error, resource)
      not_found?(error) -> not_found_message()
      true -> report_unexpected(error)
    end
  end

  # `Ash.Error.error_descriptions/1` renders the whole `Ash.Error.Invalid`
  # container, which is a debug dump. The sub-errors are rendered instead,
  # through the protocol AshPhoenix uses for form fields.
  #
  # The protocol only covers bad input. Any other `:invalid` error (a timeout, a
  # missing tenant) is our bug and takes the reported path.
  #
  # `NotFound` implements the protocol but usually renders nothing. Alone, it
  # gives the not-found message. Next to a real validation error, that error's
  # message wins.
  defp invalid_message(%Ash.Error.Invalid{errors: errors} = error, resource) do
    {input_errors, ours} = Enum.split_with(List.wrap(errors), &input_error?/1)
    messages = input_errors |> Enum.flat_map(&error_sentences(&1, resource)) |> Enum.uniq()

    cond do
      messages != [] ->
        # Our own errors are still reported when a validation message is shown.
        if ours != [], do: report_error(error)
        Enum.join(messages, "\n")

      not_found?(error) ->
        not_found_message()

      true ->
        report_error(error)
        generic_message()
    end
  end

  defp input_error?(error), do: not is_nil(AshPhoenix.FormData.Error.impl_for(error))

  defp error_sentences(error, resource) do
    error
    |> AshPhoenix.FormData.Error.to_form_error()
    |> List.wrap()
    |> Enum.map(&sentence(&1, resource))
    |> Enum.reject(&(&1 == ""))
    |> case do
      [] -> field_sentences(error, resource)
      sentences -> sentences
    end
  end

  # An input error can have no message, such as `add_error(field: :price)`. Then
  # the field is named, so the user still gets a sentence.
  defp field_sentences(%{field: field}, resource) when not is_nil(field),
    do: [invalid_field_sentence(field, resource)]

  defp field_sentences(%{fields: [_ | _] = fields}, resource),
    do: Enum.map(fields, &invalid_field_sentence(&1, resource))

  # A validation returning `{:error, "..."}` names no field. Its message is
  # shown as it is.
  defp field_sentences(%{message: message} = error, _resource)
       when is_binary(message) and message != "",
       do: [translate(message, Map.get(error, :vars))]

  defp field_sentences(_error, _resource), do: []

  defp invalid_field_sentence(field, resource),
    do: field_sentence(field, translate("is invalid", []), resource)

  @doc """
  Words the input errors among a form's `errors` that `inputs` (a set of field
  names the form renders) has no input to show, one sentence per line, or `nil`
  when there are none.

  Read from the errors themselves rather than from `AshPhoenix.Form.errors/2`,
  which drops every var with no `String.Chars` — the `%Regex{}` a message
  naming `%{match}` needs. Only the form's own errors are read: one with a path
  belongs to a nested form, which shows it. A field is named as `resource`, the
  form's, labels it.
  """
  def unplaced_message(errors, inputs, resource \\ nil) do
    case unplaced_sentences(errors, inputs, resource) do
      [] -> nil
      sentences -> Enum.join(sentences, "\n")
    end
  end

  @doc """
  The sentences `unplaced_message/2` joins, as a list, so a caller can say
  where each belongs before joining them: a sub-form's errors are worded
  against its own inputs, and the person still needs to read which item each
  one is about.
  """
  def unplaced_sentences(errors, inputs, resource \\ nil) do
    errors
    |> List.wrap()
    |> case do
      [] -> []
      errors -> Ash.Error.to_error_class(errors).errors
    end
    |> Enum.filter(&(input_error?(&1) and Map.get(&1, :path, []) in [nil, []]))
    |> Enum.flat_map(&error_unplaced_sentences(&1, inputs, resource))
    |> Enum.uniq()
  end

  # An error with no message is named by its field here too.
  defp error_unplaced_sentences(error, inputs, resource) do
    error
    |> AshPhoenix.FormData.Error.to_form_error()
    |> List.wrap()
    |> Enum.filter(fn {_field, message, _vars} -> is_binary(message) and message != "" end)
    |> case do
      [] ->
        field_sentences(error, resource)

      said ->
        said
        |> Enum.reject(fn {field, _message, _vars} -> field in inputs end)
        |> Enum.map(&sentence(&1, resource))
        |> Enum.reject(&(&1 == ""))
    end
  end

  # `to_form_error/1` gives a fragment meant to sit next to an input. Here the
  # field label goes in front: "Name: is required". Always with a colon, because
  # the text cannot tell a fragment from a sentence. The message is translated
  # first.
  defp sentence({field, message, vars}, resource) when is_binary(message) do
    message = translate(message, vars)

    cond do
      message == "" -> ""
      field in [nil, :_form] -> message
      true -> field_sentence(field, message, resource)
    end
  end

  defp sentence(_error, _resource), do: ""

  defp field_sentence(field, message, resource),
    do:
      gettext("%{field}: %{message}",
        field: Labels.name(field, resource),
        message: message
      )

  @doc """
  Renders an error's message through the host's `:error_translator`, the
  function its forms translate field errors with, or through `interpolate/2`
  when none is configured.

  Ash marks its own messages for translation, so a host that copies them into
  its catalogue (`mix ash.gen.gettext --domain errors`) has them translated in
  a flash as well as next to an input.

  A var with no `String.Chars` is handed over already rendered through
  `inspect/1`: a translator interpolating it would raise, as `interpolate/2`
  explains, and take the LiveView down with it.
  """
  def translate(message, vars) when is_binary(message) do
    vars = Enum.map(vars || [], fn {key, value} -> {key, stringifiable_var(value)} end)

    case AshQuick.Config.error_translator() do
      nil -> interpolate(message, vars)
      {mod, fun} -> apply(mod, fun, [{message, vars}])
    end
  end

  @doc """
  An error with each of its vars that has no `String.Chars` rendered through
  `inspect/1`, for a form's `transform_errors`.

  AshPhoenix drops such a var before a form shows its errors, so a message
  naming it (`must match %{match}`) shows its placeholder under the input.
  Rendered here, it shows the value, as the same message does in a flash.
  """
  def renderable_vars(_source, %{vars: vars} = error) when is_list(vars) or is_map(vars),
    do: %{error | vars: Enum.map(vars, fn {key, value} -> {key, stringifiable_var(value)} end)}

  def renderable_vars(_source, error), do: error

  # Kept as they are when they can be rendered, so a translator still gets the
  # integer `:count` for plurals.
  defp stringifiable_var(value) when is_list(value), do: var_to_string(value)

  defp stringifiable_var(value),
    do: if(String.Chars.impl_for(value), do: value, else: inspect(value))

  @doc """
  Substitutes an error's `vars` into the `%{key}` placeholders of its message.

  The vars an error carries are not all meant for its message. `validate
  match/2` always carries the `%Regex{}` it tested against, whatever the message
  says, and a Regex has no `String.Chars` — so stringifying every var turns a
  refused input into a crashed LiveView, and the person never sees why. Only the
  vars the message names are rendered, and one with no `String.Chars` is
  rendered through `inspect/1` rather than raising.
  """
  def interpolate(message, vars) when is_binary(message) do
    Enum.reduce(vars || [], message, fn {key, value}, acc ->
      placeholder = "%{#{key}}"

      if String.contains?(acc, placeholder),
        do: String.replace(acc, placeholder, var_to_string(value)),
        else: acc
    end)
  end

  # A list only converts when it is chardata, so a list of atoms (`one_of: [:a,
  # :b]`) raises in `to_string/1`.
  defp var_to_string(value) when is_list(value) do
    List.to_string(value)
  rescue
    ArgumentError -> inspect(value)
  end

  defp var_to_string(value) do
    if String.Chars.impl_for(value), do: to_string(value), else: inspect(value)
  end

  defp report_unexpected(error) do
    report_error(error)
    generic_message()
  end

  defp report_error(error) do
    stacktrace = current_stacktrace()

    if is_exception(error) do
      Tower.report_exception(error, stacktrace)
    else
      Tower.report(:error, error, stacktrace)
    end

    :ok
  end

  defp current_stacktrace do
    {:current_stacktrace, trace} = Process.info(self(), :current_stacktrace)
    trace
  end
end

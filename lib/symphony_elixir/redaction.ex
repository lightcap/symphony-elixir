defmodule SymphonyElixir.Redaction do
  @moduledoc false

  @redacted "[REDACTED]"
  @sensitive_key_pattern ~r/(api[_-]?key|authorization|password|secret|credential|cookie|access[_-]?token|refresh[_-]?token|auth[_-]?token|chatgpt[_-]?auth[_-]?tokens)/i
  @sensitive_env_key_pattern ~r/(api[_-]?key|authorization|password|passwd|secret|credential|cookie|token|auth)/i
  @min_sensitive_value_length 8
  @ignored_sensitive_values MapSet.new([
                              "0",
                              "1",
                              "api_key",
                              "apikey",
                              "change_me",
                              "changeme",
                              "credential",
                              "example",
                              "false",
                              "key",
                              "nil",
                              "none",
                              "null",
                              "password",
                              "secret",
                              "test",
                              "token",
                              "true",
                              "undefined"
                            ])

  @spec redact(term(), keyword()) :: term()
  def redact(value, opts \\ []) do
    max_string_chars = Keyword.get(opts, :max_string_chars)
    sensitive_values = sensitive_values(opts)

    do_redact(value, max_string_chars, sensitive_values)
  end

  @spec redact_text(String.t(), keyword()) :: String.t()
  def redact_text(value, opts \\ []) when is_binary(value) do
    max_string_chars = Keyword.get(opts, :max_string_chars)
    sensitive_values = sensitive_values(opts)

    redact_text_value(value, max_string_chars, sensitive_values)
  end

  defp do_redact(%_{} = value, _max_string_chars, _sensitive_values), do: value

  defp do_redact(%{} = value, max_string_chars, sensitive_values) do
    Map.new(value, fn {key, nested_value} ->
      if sensitive_key?(key) do
        {key, @redacted}
      else
        {key, do_redact(nested_value, max_string_chars, sensitive_values)}
      end
    end)
  end

  defp do_redact(value, max_string_chars, sensitive_values) when is_list(value) do
    Enum.map(value, &do_redact(&1, max_string_chars, sensitive_values))
  end

  defp do_redact(value, max_string_chars, sensitive_values) when is_binary(value) do
    redact_text_value(value, max_string_chars, sensitive_values)
  end

  defp do_redact(value, _max_string_chars, _sensitive_values), do: value

  defp sensitive_values(opts) do
    opts
    |> Keyword.get(:extra_values, [])
    |> List.wrap()
    |> Enum.concat(sensitive_env_values())
    |> normalize_sensitive_values()
  end

  defp sensitive_env_values do
    System.get_env()
    |> Enum.flat_map(fn {key, value} ->
      if sensitive_env_key?(key), do: [value], else: []
    end)
  end

  defp normalize_sensitive_values(values) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&ignored_sensitive_value?/1)
    |> Enum.uniq()
    |> Enum.sort_by(&byte_size/1, :desc)
  end

  defp ignored_sensitive_value?(value) when is_binary(value) do
    normalized = String.downcase(value)

    String.length(value) < @min_sensitive_value_length or
      MapSet.member?(@ignored_sensitive_values, normalized)
  end

  defp sensitive_env_key?(key) do
    key
    |> to_string()
    |> underscore_key()
    |> String.match?(@sensitive_env_key_pattern)
  end

  defp sensitive_key?(key) do
    key
    |> to_string()
    |> underscore_key()
    |> String.match?(@sensitive_key_pattern)
  end

  defp underscore_key(value) do
    value
    |> String.replace(~r/([a-z0-9])([A-Z])/, "\\1_\\2")
    |> String.downcase()
  end

  defp truncate_string(value, max_string_chars) when is_integer(max_string_chars) and max_string_chars >= 0 do
    if String.length(value) > max_string_chars do
      String.slice(value, 0, max_string_chars) <> "...<truncated>"
    else
      value
    end
  end

  defp truncate_string(value, _max_string_chars), do: value

  defp redact_known_values(value, sensitive_values) when is_binary(value) and is_list(sensitive_values) do
    Enum.reduce(sensitive_values, value, fn sensitive_value, redacted ->
      String.replace(redacted, sensitive_value, @redacted)
    end)
  end

  defp redact_text_value(value, max_string_chars, sensitive_values) when is_binary(value) do
    value
    |> redact_known_values(sensitive_values)
    |> redact_json_like_text()
    |> redact_key_value_text()
    |> redact_header_like_text()
    |> truncate_string(max_string_chars)
  end

  defp redact_json_like_text(value) when is_binary(value) do
    String.replace(
      value,
      ~r/("(?:api[_-]?key|authorization|password|secret|credential|cookie|access[_-]?token|refresh[_-]?token|auth[_-]?token|chatgpt[_-]?auth[_-]?tokens)"\s*:\s*)"(?:\\.|[^"])*"/i,
      "\\1\"[REDACTED]\""
    )
  end

  defp redact_header_like_text(value) when is_binary(value) do
    value
    |> String.replace(~r/(authorization\s*[:=]\s*)(bearer\s+)?[^\s,;]+/i, "\\1\\2[REDACTED]")
    |> String.replace(~r/((?:set-)?cookie\s*[:=]\s*)[^\r\n;]+/i, "\\1[REDACTED]")
  end

  defp redact_key_value_text(value) when is_binary(value) do
    String.replace(
      value,
      ~r/\b(api[_-]?key|password|secret|credential|access[_-]?token|refresh[_-]?token|auth[_-]?token|chatgpt[_-]?auth[_-]?tokens)\b(\s*(?:[:=]|\s)\s*)[^\s,;]+/i,
      "\\1\\2[REDACTED]"
    )
  end
end

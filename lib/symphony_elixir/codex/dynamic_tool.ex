defmodule SymphonyElixir.Codex.DynamicTool do
  @moduledoc """
  Executes client-side tool calls requested by Codex app-server turns.
  """

  alias SymphonyElixir.{Config, Linear.Client}

  @linear_graphql_tool "linear_graphql"
  @linear_graphql_description """
  Execute a raw GraphQL query against Linear using Symphony's configured auth. Mutations require explicit Symphony configuration.
  """
  @linear_graphql_input_schema %{
    "type" => "object",
    "additionalProperties" => false,
    "required" => ["query"],
    "properties" => %{
      "query" => %{
        "type" => "string",
        "description" => "GraphQL query document to execute against Linear. Mutations are rejected unless explicitly enabled."
      },
      "variables" => %{
        "type" => ["object", "null"],
        "description" => "Optional GraphQL variables object.",
        "additionalProperties" => true
      }
    }
  }

  @spec execute(String.t() | nil, term(), keyword()) :: map()
  def execute(tool, arguments, opts \\ []) do
    case tool do
      @linear_graphql_tool ->
        if linear_graphql_enabled?(opts) do
          execute_linear_graphql(arguments, opts)
        else
          failure_response(tool_error_payload(:linear_graphql_disabled))
        end

      other ->
        failure_response(%{
          "error" => %{
            "message" => "Unsupported dynamic tool: #{inspect(other)}.",
            "supportedTools" => supported_tool_names(opts)
          }
        })
    end
  end

  @spec tool_specs(keyword()) :: [map()]
  def tool_specs(opts \\ []) do
    if linear_graphql_enabled?(opts) do
      [
        %{
          "name" => @linear_graphql_tool,
          "description" => @linear_graphql_description,
          "inputSchema" => @linear_graphql_input_schema
        }
      ]
    else
      []
    end
  end

  defp execute_linear_graphql(arguments, opts) do
    linear_client = Keyword.get(opts, :linear_client, &Client.graphql/3)

    with {:ok, query, variables} <- normalize_linear_graphql_arguments(arguments),
         :ok <- validate_linear_graphql_document(query, opts),
         {:ok, response} <- linear_client.(query, variables, []) do
      graphql_response(response)
    else
      {:error, reason} ->
        failure_response(tool_error_payload(reason))
    end
  end

  defp normalize_linear_graphql_arguments(arguments) when is_binary(arguments) do
    case String.trim(arguments) do
      "" -> {:error, :missing_query}
      query -> {:ok, query, %{}}
    end
  end

  defp normalize_linear_graphql_arguments(arguments) when is_map(arguments) do
    case normalize_query(arguments) do
      {:ok, query} ->
        case normalize_variables(arguments) do
          {:ok, variables} ->
            {:ok, query, variables}

          {:error, reason} ->
            {:error, reason}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp normalize_linear_graphql_arguments(_arguments), do: {:error, :invalid_arguments}

  defp normalize_query(arguments) do
    case Map.get(arguments, "query") || Map.get(arguments, :query) do
      query when is_binary(query) ->
        case String.trim(query) do
          "" -> {:error, :missing_query}
          trimmed -> {:ok, trimmed}
        end

      _ ->
        {:error, :missing_query}
    end
  end

  defp normalize_variables(arguments) do
    case Map.get(arguments, "variables") || Map.get(arguments, :variables) || %{} do
      variables when is_map(variables) -> {:ok, variables}
      _ -> {:error, :invalid_variables}
    end
  end

  defp validate_linear_graphql_document(query, opts) when is_binary(query) do
    if linear_graphql_mutation?(query) and !linear_graphql_mutations_allowed?(opts) do
      {:error, :linear_graphql_mutation_disabled}
    else
      :ok
    end
  end

  defp linear_graphql_mutation?(query) when is_binary(query) do
    scan_graphql_for_mutation(query, 0, true)
  end

  defp scan_graphql_for_mutation(<<>>, _depth, _expecting_definition?), do: false

  defp scan_graphql_for_mutation(<<?#, rest::binary>>, depth, expecting_definition?) do
    rest
    |> skip_graphql_comment()
    |> scan_graphql_for_mutation(depth, expecting_definition?)
  end

  defp scan_graphql_for_mutation(<<"\"\"\"", rest::binary>>, depth, expecting_definition?) do
    rest
    |> skip_graphql_block_string()
    |> scan_graphql_for_mutation(depth, expecting_definition?)
  end

  defp scan_graphql_for_mutation(<<?", rest::binary>>, depth, expecting_definition?) do
    rest
    |> skip_graphql_string()
    |> scan_graphql_for_mutation(depth, expecting_definition?)
  end

  defp scan_graphql_for_mutation(<<?{, rest::binary>>, depth, _expecting_definition?),
    do: scan_graphql_for_mutation(rest, depth + 1, false)

  defp scan_graphql_for_mutation(<<?}, rest::binary>>, depth, expecting_definition?) do
    next_depth = max(depth - 1, 0)
    scan_graphql_for_mutation(rest, next_depth, next_depth == 0 or expecting_definition?)
  end

  defp scan_graphql_for_mutation(<<char, _rest::binary>> = query, depth, expecting_definition?)
       when char in ?A..?Z or char in ?a..?z or char == ?_ do
    {name, rest} = take_graphql_name(query, "")

    case next_graphql_definition_state(name, depth, expecting_definition?) do
      :mutation -> true
      next_expectation -> scan_graphql_for_mutation(rest, depth, next_expectation)
    end
  end

  defp scan_graphql_for_mutation(<<_char, rest::binary>>, depth, expecting_definition?),
    do: scan_graphql_for_mutation(rest, depth, expecting_definition?)

  defp skip_graphql_comment(<<"\r\n", rest::binary>>), do: rest
  defp skip_graphql_comment(<<"\r", rest::binary>>), do: rest
  defp skip_graphql_comment(<<"\n", rest::binary>>), do: rest
  defp skip_graphql_comment(<<_char, rest::binary>>), do: skip_graphql_comment(rest)
  defp skip_graphql_comment(<<>>), do: <<>>

  defp skip_graphql_block_string(<<"\"\"\"", rest::binary>>), do: rest
  defp skip_graphql_block_string(<<_char, rest::binary>>), do: skip_graphql_block_string(rest)
  defp skip_graphql_block_string(<<>>), do: <<>>

  defp skip_graphql_string(<<"\\", _escaped, rest::binary>>), do: skip_graphql_string(rest)
  defp skip_graphql_string(<<?", rest::binary>>), do: rest
  defp skip_graphql_string(<<_char, rest::binary>>), do: skip_graphql_string(rest)
  defp skip_graphql_string(<<>>), do: <<>>

  defp take_graphql_name(<<char, rest::binary>>, acc)
       when char in ?A..?Z or char in ?a..?z or char in ?0..?9 or char == ?_ do
    take_graphql_name(rest, <<acc::binary, char>>)
  end

  defp take_graphql_name(rest, acc), do: {acc, rest}

  defp next_graphql_definition_state("mutation", 0, true), do: :mutation
  defp next_graphql_definition_state(name, 0, true) when name in ["query", "subscription", "fragment"], do: false
  defp next_graphql_definition_state(_name, _depth, expecting_definition?), do: expecting_definition?

  defp graphql_response(response) do
    success =
      case response do
        %{"errors" => errors} when is_list(errors) and errors != [] -> false
        %{errors: errors} when is_list(errors) and errors != [] -> false
        _ -> true
      end

    dynamic_tool_response(success, encode_payload(response))
  end

  defp failure_response(payload) do
    dynamic_tool_response(false, encode_payload(payload))
  end

  defp dynamic_tool_response(success, output) when is_boolean(success) and is_binary(output) do
    %{
      "success" => success,
      "output" => output,
      "contentItems" => [
        %{
          "type" => "inputText",
          "text" => output
        }
      ]
    }
  end

  defp encode_payload(payload) when is_map(payload) or is_list(payload) do
    Jason.encode!(payload, pretty: true)
  end

  defp encode_payload(payload), do: inspect(payload)

  defp tool_error_payload(:missing_query) do
    %{
      "error" => %{
        "message" => "`linear_graphql` requires a non-empty `query` string."
      }
    }
  end

  defp tool_error_payload(:invalid_arguments) do
    %{
      "error" => %{
        "message" => "`linear_graphql` expects either a GraphQL query string or an object with `query` and optional `variables`."
      }
    }
  end

  defp tool_error_payload(:invalid_variables) do
    %{
      "error" => %{
        "message" => "`linear_graphql.variables` must be a JSON object when provided."
      }
    }
  end

  defp tool_error_payload(:linear_graphql_disabled) do
    %{
      "error" => %{
        "message" => "`linear_graphql` is disabled. Set `codex.linear_graphql_enabled: true` to expose it to Codex."
      }
    }
  end

  defp tool_error_payload(:linear_graphql_mutation_disabled) do
    %{
      "error" => %{
        "message" => "`linear_graphql` mutations are disabled. Set `codex.linear_graphql_allow_mutations: true` only for trusted workflows that need Linear writes."
      }
    }
  end

  defp tool_error_payload(:missing_linear_api_token) do
    %{
      "error" => %{
        "message" => "Symphony is missing Linear auth. Set `linear.api_key` in `WORKFLOW.md` or export `LINEAR_API_KEY`."
      }
    }
  end

  defp tool_error_payload({:linear_api_status, status}) do
    %{
      "error" => %{
        "message" => "Linear GraphQL request failed with HTTP #{status}.",
        "status" => status
      }
    }
  end

  defp tool_error_payload({:linear_api_request, reason}) do
    %{
      "error" => %{
        "message" => "Linear GraphQL request failed before receiving a successful response.",
        "reason" => inspect(reason)
      }
    }
  end

  defp tool_error_payload(reason) do
    %{
      "error" => %{
        "message" => "Linear GraphQL tool execution failed.",
        "reason" => inspect(reason)
      }
    }
  end

  defp supported_tool_names(opts) do
    Enum.map(tool_specs(opts), & &1["name"])
  end

  defp linear_graphql_enabled?(opts) do
    configured_boolean(opts, :linear_graphql_enabled, false)
  end

  defp linear_graphql_mutations_allowed?(opts) do
    configured_boolean(opts, :linear_graphql_allow_mutations, false)
  end

  defp configured_boolean(opts, field, default) do
    case Keyword.fetch(opts, field) do
      {:ok, value} -> value == true
      :error -> codex_config_value(opts, field, default) == true
    end
  end

  defp codex_config_value(opts, field, default) do
    opts
    |> configured_codex()
    |> case do
      %{} = codex -> Map.get(codex, field, Map.get(codex, Atom.to_string(field), default))
      _ -> default
    end
  end

  defp configured_codex(opts) do
    cond do
      match?(%{}, Keyword.get(opts, :codex)) ->
        Keyword.fetch!(opts, :codex)

      match?(%{}, Keyword.get(opts, :settings)) ->
        settings = Keyword.fetch!(opts, :settings)
        Map.get(settings, :codex) || Map.get(settings, "codex")

      true ->
        Config.settings!().codex
    end
  rescue
    ArgumentError -> %{}
  end
end

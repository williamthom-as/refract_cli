defmodule Refract.CLI.Output do
  @moduledoc false

  alias Refract.CLI.Answer
  alias Refract.CLI.Ctx
  alias Refract.CLI.Layout
  alias Refract.CLI.Opts
  alias Refract.CLI.Plugins
  alias Refract.Writer.Lookup, as: WriterLookup

  @spec render(Refract.CLI.Command.result(), Ctx.t()) :: {:ok, 0 | 1} | {:error, String.t()}

  def render({:answer, %Answer{writes: writes} = answer}, %Ctx{} = ctx) do
    with :ok <- write_files(writes, ctx.output_opts),
         :ok <- write_answer(answer, ctx),
         do: {:ok, exit_code(answer)}
  end

  def render({:data, table}, %Ctx{table: true} = ctx) do
    with :ok <- write_text_to_output(Layout.text(table), ctx), do: {:ok, 0}
  end

  def render({:data, table}, %Ctx{} = ctx) do
    with :ok <- write_rows_to_output(table, ctx), do: {:ok, 0}
  end

  defp write_answer(%Answer{table: table}, %Ctx{csv: true} = ctx),
    do: write_rows_to_output(table, ctx)

  defp write_answer(%Answer{table: table}, %Ctx{output: path} = ctx) when is_binary(path),
    do: write_rows_to_output(table, ctx)

  defp write_answer(answer, ctx), do: write_text_to_output(answer_text(answer), ctx)

  defp answer_text(%Answer{title: title, footer: footer} = answer) do
    tables =
      answer
      |> shown_tables()
      |> Enum.reject(&(&1.rows |> Enum.empty?()))
      |> Enum.map_join("\n", &Layout.text/1)

    text_line(title) <> tables <> text_line(footer)
  end

  defp shown_tables(%Answer{shown: nil, table: table}), do: [table]
  defp shown_tables(%Answer{shown: shown}) when is_list(shown), do: shown
  defp shown_tables(%Answer{shown: shown}), do: [shown]

  defp text_line(nil), do: ""
  defp text_line(text), do: text <> "\n"

  defp exit_code(%Answer{found: true}), do: 1
  defp exit_code(%Answer{found: false}), do: 0

  defp write_text_to_output(text, %Ctx{output: nil, out: out}), do: IO.write(out, text)

  defp write_text_to_output(text, %Ctx{output: path}),
    do: path |> File.write(text) |> file_written(path)

  defp write_rows_to_output(table, %Ctx{output: nil, out: out}), do: write_csv(table, out)

  defp write_rows_to_output(table, %Ctx{output: path, output_opts: pairs}) do
    with {:ok, writer, opts} <- file_writer(path, pairs) do
      table.rows
      |> writer.write(path, [header: table.header] ++ opts)
      |> file_written(path)
    end
  end

  defp write_csv(table, out) do
    table.rows
    |> Refract.CSV.encode(header: table.header, escape_formulas: false)
    |> Enum.each(&IO.write(out, &1))
  end

  defp write_files(writes, pairs), do: Enum.reduce_while(writes, :ok, &write_file(&1, &2, pairs))

  defp write_file({path, header, rows}, :ok, pairs) do
    with {:ok, writer, opts} <- file_writer(path, pairs),
         :ok <- make_folder(path),
         :ok <- rows |> writer.write(path, [header: header] ++ opts) |> file_written(path) do
      {:cont, :ok}
    else
      error -> {:halt, error}
    end
  end

  defp file_writer(path, pairs) do
    with {:ok, writer} <- find_writer(path),
         {:ok, opts} <- writer_options(writer, pairs),
         do: {:ok, writer, opts}
  end

  defp find_writer(path) do
    with {:error, {:unsupported, extension}} <- WriterLookup.for_path(path, Plugins.writers()),
         do: {:error, handle_no_writer(extension, Plugins.plugin_for(extension))}
  end

  defp handle_no_writer(extension, {:ok, plugin}),
    do: "no writer for .#{extension} files, add one with: refract plugins add #{plugin}"

  defp handle_no_writer(extension, :error), do: "no writer for .#{extension} files"

  defp writer_options(writer, pairs),
    do: Opts.to_options(pairs, writer.encode_options(), writer_name(writer))

  defp writer_name(writer),
    do: "the #{writer |> Module.split() |> List.last() |> String.downcase()} writer"

  defp make_folder(path) do
    folder = Path.dirname(path)

    folder |> File.mkdir_p() |> folder_made(folder)
  end

  defp folder_made(:ok, _folder), do: :ok

  defp folder_made({:error, reason}, folder),
    do: {:error, "cannot make #{folder}: #{:file.format_error(reason)}"}

  defp file_written(:ok, _path), do: :ok

  defp file_written({:error, reason}, path),
    do: {:error, "cannot write #{path}: #{:file.format_error(reason)}"}
end

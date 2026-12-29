defmodule PhilomenaWeb.DocumentationController do
  use PhilomenaWeb, :controller

  alias Philomena.StaticPages
  alias PhilomenaWeb.MarkdownRenderer

  action_fallback PhilomenaWeb.FallbackController

  def show(conn, %{"id" => "shortcuts"}),
    do: render(conn, :shortcuts, title: "Keyboard Shortcuts")

  def show(conn, %{"id" => "api"}) do
    licensing =
      with {:ok, static_page} <- StaticPages.show_page(conn.assigns.actor, "api_licensing") do
        MarkdownRenderer.render_unsafe(static_page.body, conn)
      else
        _ ->
          nil
      end

    examples =
      %{
        comment: 1000,
        image: 1,
        tag: "artist-colon-atryl",
        post: 2_730_144,
        profile: 216_494,
        filter: 56027,
        post_path: {"dis", "ask-the-mods-anything", 2_761_095},
        comment_query: "image_id:1000000",
        gallery_query: "title:mean*",
        filter_query: "name:default",
        post_query: "subject:time wasting thread",
        image_query: "safe",
        tag_query: "analyzed_name:wing",
        oembed_url: "https://derpicdn.net/img/2012/1/2/3/full.png",
        reverse_search_url: "https://derpicdn.net/img/2019/12/24/2228439/full.jpg",
        upload: %{
          image: %{
            description: "Descriptions render *Markdown*.\n",
            tag_input: "safe, derpy hooves, pegasus, muffin, spider-man",
            sources: %{0 => %{source: "https://derpibooru.org/images/0"}}
          },
          url: "https://derpicdn.net/img/view/2012/1/2/0.jpg"
        }
      }

    render(conn, :api,
      title: "API",
      api_licensing: licensing,
      examples: examples,
      oembed_provider: "derpibooru",
      oembed_provider_name: "Derpibooru"
    )
  end

  def show(conn, %{"id" => "search_syntax"}) do
    examples =
      %{
        tag: "pinkie pie",
        tag_with_alias: {"twilight sparkle", "ts"},
        tag_with_case_folding: {"pinkie pie", "Pinkie Pie"},
        namespace: "spoiler:s04",
        wildcard_meta_star: {"apple*", "apple bloom", "applejack", "apple"},
        wildcard_meta_question: {"t?ixie", "trixie", "twixie"},
        parentheses: {"rose \\(flower\\)", ~s{"rose (flower)"}, "rose (flower)"},
        fuzzy: {"fluttersho", "fluttershy"},
        negation: "fluttershy",
        conjunction: {"fluttershy", "pinkie pie"},
        disjunction: {"rarity", "pinkie pie"},
        compound_expressions: {"twilight sparkle", "fluttershy", "pinkie pie"},
        compound_negation: {"pinkamena diane pie", "grimdark"},
        boosting: {"pinkie pie", "tara strong"}
      }

    render(conn, :search_syntax, title: "Search Syntax", examples: examples)
  end

  def show(_conn, _params), do: {:error, :not_found}
end

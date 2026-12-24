defmodule SpitegearWeb.CoreComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias SpitegearWeb.CoreComponents

  # Tailwind 4 hides `[hidden]` elements with `!important`, so `JS.show` alone
  # can no longer reveal them: the attribute has to come off too.
  describe "flash_group/1 connection flashes" do
    setup do
      html = render_component(&CoreComponents.flash_group/1, flash: %{})
      %{doc: Floki.parse_fragment!(html)}
    end

    for id <- ~w(client-error server-error) do
      test "##{id} drops `hidden` on disconnect and restores it on reconnect", %{doc: doc} do
        id = unquote(id)
        assert [_] = Floki.find(doc, "##{id}[hidden]")

        assert ["remove_attr", %{"attr" => "hidden", "to" => ".phx-#{id} ##{id}"}] in commands(
                 doc,
                 id,
                 "phx-disconnected"
               )

        assert ["set_attr", %{"attr" => ["hidden", ""]}] in commands(doc, id, "phx-connected")
      end
    end
  end

  defp commands(doc, id, binding) do
    [json] = Floki.attribute(doc, "##{id}", binding)
    Jason.decode!(json)
  end
end

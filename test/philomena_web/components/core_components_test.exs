defmodule PhilomenaWeb.CoreComponentsTest do
  use ExUnit.Case, async: true

  alias PhilomenaWeb.CoreComponents

  describe "distance_of_time_in_words/2" do
    def with_second_offset(offset) do
      time_1 = DateTime.utc_now()
      time_2 = DateTime.shift(time_1, microsecond: {trunc(offset * 1_000_000), 0})

      CoreComponents.distance_of_time_in_words(time_2, time_1)
    end

    test "rounds elapsed units" do
      assert with_second_offset(-(7.75 * 60 * 60 * 24)) == "8 days"
      assert with_second_offset(+(5.75 * 60 * 60)) == "about 6 hours"
      assert with_second_offset(-(547.75 * 60 * 60 * 24)) == "about a year"
      assert with_second_offset(+(548 * 60 * 60 * 24)) == "2 years"
    end
  end
end

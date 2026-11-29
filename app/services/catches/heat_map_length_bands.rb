module Catches
  # The walleye length bands on the heat map, in centimetres as anglers talk
  # about them. A catch on a boundary belongs to the band above it: 45 cm is
  # in 45–55, 61 cm is in the top band.
  module HeatMapLengthBands
    CM_PER_INCH = 2.54
    # key => [label, lower cm (nil: none), upper cm (nil: none)]
    BANDS = {
      "under_45" => ["Under 45 cm", nil, 45],
      "45_55" => ["45 – 55 cm", 45, 55],
      "55_61" => ["55 – 61 cm", 55, 61],
      "over_61" => ["61 cm and over", 61, nil]
    }.freeze
    KEYS = BANDS.keys.freeze

    def self.label(key)
      BANDS.fetch(key).first
    end

    # [lower, upper] in inches, lower inclusive and upper exclusive, either
    # nil when open. Catch lengths are stored in inches to two decimals, so
    # the bounds are rounded the same way: a 55 cm fish is stored as 21.65 in
    # and must land in 55–61, not below it.
    def self.inch_range(key)
      _label, lower, upper = BANDS.fetch(key)
      [lower, upper].map { |cm| cm && (cm / CM_PER_INCH).round(2) }
    end
  end
end

module HTTP2
  # :nodoc:
  module Utils
    def self.normalize_authority(value : String, default_port : String) : Bytes
      bytes = value.to_slice
      bytes = bytes[0...(-default_port.size)] if value.ends_with?(default_port)
      bytes
    end

    def self.default_port_with_colon(scheme : String?) : String
      return "" unless scheme

      if scheme.compare("http", case_insensitive: true) == 0
        ":80"
      elsif scheme.compare("https", case_insensitive: true) == 0
        ":443"
      else
        ""
      end
    end

    def self.case_insensitive_eq?(a : Bytes, b : Bytes) : Bool
      return false unless a.size == b.size

      ap, bp = a.to_unsafe, b.to_unsafe
      limit = ap + a.size

      until ap == limit
        unless ap.value == bp.value # fast-path
          unless downcase_byte(ap.value) == downcase_byte(bp.value) # slow-path
            return false
          end
        end
        ap += 1
        bp += 1
      end

      true
    end

    def self.downcase_byte(byte : UInt8) : UInt8
      if 'A'.ord <= byte <= 'Z'.ord
        byte + 32
      else
        byte
      end
    end
  end
end

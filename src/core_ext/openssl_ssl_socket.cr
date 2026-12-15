require "openssl"

lib LibSSL
  SSL3_RT_HANDSHAKE             = 22
  SSL3_MT_CERTIFICATE_REQUEST   = 13
  SSL_CTRL_SET_MSG_CALLBACK_ARG = 16

  alias MessageCallback = (Int32, Int32, Int32, Void*, LibC::SizeT, SSL, Void*) -> Void

  fun ssl_set_msg_callback = SSL_set_msg_callback(ssl : SSL, callback : Void*) : Void
end

class OpenSSL::SSL::Socket
  # Replaces the socket's message callback. The callback must not capture local
  # variables or perform TLS I/O. The caller must keep *arg* alive until cleared.
  # Pass nil to disable the callback.
  def set_msg_callback(callback : LibSSL::MessageCallback?, arg : Void* = Pointer(Void).null) : Nil
    LibSSL.ssl_ctrl(@ssl, LibSSL::SSL_CTRL_SET_MSG_CALLBACK_ARG, 0, arg)
    LibSSL.ssl_set_msg_callback(@ssl, callback ? callback.pointer : Pointer(Void).null)
  end
end

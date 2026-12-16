module Api
  module V1
    # Proves the token and the path through the tunnel; it touches no data.
    class PingController < Api::InternalController
      def show = render(json: { ok: true })
    end
  end
end

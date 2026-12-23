# Pages a Client reaches through their private link, without a login (docs/adr/0003).
class External::BaseController < ApplicationController
  allow_unauthenticated_access
end

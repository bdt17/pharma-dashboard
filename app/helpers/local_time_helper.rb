# Times on screen, in the signed-in organization's own time zone and always
# labelled ("2026-12-30 14:00 MST"). See Organization#local_time.
module LocalTimeHelper
  def local_time(time, format = Organization::LOCAL_TIME_FORMAT)
    (current_organization || Organization.new).local_time(time, format)
  end
end

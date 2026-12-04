return function(pos, look, wait)
	workspace.CurrentCamera.CFrame = CFrame.lookAt(pos, look)
	task.wait(wait or 2)
end
